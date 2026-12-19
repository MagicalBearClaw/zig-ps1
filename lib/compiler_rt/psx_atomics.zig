//! Atomic libcalls for the PlayStation.
//!
//! Its CPU (R3000A, MIPS I) has no LL/SC, so LLVM turns atomic read-modify-write operations into
//! calls: `__sync_*_N` for 1, 2 and 4 bytes, `__atomic_*_N` mostly for 8 bytes, and the generic
//! `__atomic_*` for other sizes. GCC calls `__atomic_*_N` for every size. The generic
//! implementation in atomics.zig cannot be used: its spinlocks need an atomic exchange.
//!
//! The PS1 has one CPU, and only an interrupt handler can run between two instructions of a
//! program. So each function masks interrupts, does plain loads and stores, and restores SR.
//! Restoring the old value rather than setting IEc keeps interrupts off for a caller that had them
//! off. This does not order anything against DMA.
//!
//! The memory order arguments are ignored. Masking interrupts orders everything, and the R3000A
//! has no data cache and accesses memory in program order.
//!
//! The LLVM fork has the same functions in compiler-rt/lib/builtins/mips/psx_atomic.c.

const std = @import("std");
const symbol = @import("../compiler_rt.zig").symbol;

/// Clears IEc, the interrupt enable bit of SR (COP0 register 12), and returns the old SR.
///
/// The result of mfc0 cannot be read by the next instruction, and an interrupt can still be taken
/// in the two instructions after mtc0.
inline fn maskInterrupts() u32 {
    return asm volatile (
        \\.set push
        \\.set noreorder
        \\.set noat
        \\mfc0 %[sr], $12
        \\addiu $1, $zero, -2
        \\and $1, %[sr], $1
        \\mtc0 $1, $12
        \\nop
        \\nop
        \\.set pop
        : [sr] "=r" (-> u32),
        :
        : .{ .r1 = true, .memory = true });
}

inline fn restoreInterrupts(sr: u32) void {
    asm volatile ("mtc0 %[sr], $12"
        :
        : [sr] "r" (sr),
        : .{ .memory = true });
}

const Op = enum {
    add,
    sub,
    @"and",
    @"or",
    xor,
    nand,
    min,
    max,
    umin,
    umax,

    inline fn apply(comptime op: Op, comptime T: type, old: T, operand: T) T {
        const S = @Int(.signed, @bitSizeOf(T));
        return switch (op) {
            .add => old +% operand,
            .sub => old -% operand,
            .@"and" => old & operand,
            .@"or" => old | operand,
            .xor => old ^ operand,
            .nand => ~(old & operand),
            .min => @bitCast(@min(@as(S, @bitCast(old)), @as(S, @bitCast(operand)))),
            .max => @bitCast(@max(@as(S, @bitCast(old)), @as(S, @bitCast(operand)))),
            .umin => @min(old, operand),
            .umax => @max(old, operand),
        };
    }
};

fn ReadModifyWrite(comptime T: type, comptime op: Op) type {
    return struct {
        const Result = enum { old, new };

        inline fn run(ptr: *volatile T, operand: T, comptime result: Result) T {
            const sr = maskInterrupts();
            const old = ptr.*;
            const new = op.apply(T, old, operand);
            ptr.* = new;
            restoreInterrupts(sr);
            return if (result == .old) old else new;
        }

        fn syncFetchOp(ptr: *volatile T, operand: T) callconv(.c) T {
            return run(ptr, operand, .old);
        }
        fn syncOpFetch(ptr: *volatile T, operand: T) callconv(.c) T {
            return run(ptr, operand, .new);
        }
        fn atomicFetchOp(ptr: *volatile T, operand: T, _: c_int) callconv(.c) T {
            return run(ptr, operand, .old);
        }
        fn atomicOpFetch(ptr: *volatile T, operand: T, _: c_int) callconv(.c) T {
            return run(ptr, operand, .new);
        }
    };
}

fn Sized(comptime T: type) type {
    return struct {
        // Aligned loads and stores up to 4 bytes are single instructions.
        const single_access = @sizeOf(T) <= 4;

        inline fn load(ptr: *const volatile T) T {
            if (single_access) return ptr.*;
            const sr = maskInterrupts();
            defer restoreInterrupts(sr);
            return ptr.*;
        }

        inline fn store(ptr: *volatile T, value: T) void {
            if (single_access) {
                ptr.* = value;
                return;
            }
            const sr = maskInterrupts();
            defer restoreInterrupts(sr);
            ptr.* = value;
        }

        inline fn exchange(ptr: *volatile T, value: T) T {
            const sr = maskInterrupts();
            defer restoreInterrupts(sr);
            const old = ptr.*;
            ptr.* = value;
            return old;
        }

        /// Returns the old value: the exchange was done if it equals `expected`.
        inline fn compareExchange(ptr: *volatile T, expected: T, desired: T) T {
            const sr = maskInterrupts();
            defer restoreInterrupts(sr);
            const old = ptr.*;
            if (old == expected) ptr.* = desired;
            return old;
        }

        fn atomicLoad(ptr: *const volatile T, _: c_int) callconv(.c) T {
            return load(ptr);
        }
        fn atomicStore(ptr: *volatile T, value: T, _: c_int) callconv(.c) void {
            store(ptr, value);
        }
        fn atomicExchange(ptr: *volatile T, value: T, _: c_int) callconv(.c) T {
            return exchange(ptr, value);
        }
        fn atomicCompareExchange(ptr: *volatile T, expected: *T, desired: T, _: c_int, _: c_int) callconv(.c) bool {
            const wanted = expected.*;
            const old = compareExchange(ptr, wanted, desired);
            if (old == wanted) return true;
            expected.* = old;
            return false;
        }

        fn syncValCompareAndSwap(ptr: *volatile T, expected: T, desired: T) callconv(.c) T {
            return compareExchange(ptr, expected, desired);
        }
        fn syncBoolCompareAndSwap(ptr: *volatile T, expected: T, desired: T) callconv(.c) bool {
            return compareExchange(ptr, expected, desired) == expected;
        }
        fn syncLockTestAndSet(ptr: *volatile T, value: T) callconv(.c) T {
            return exchange(ptr, value);
        }
        fn syncLockRelease(ptr: *volatile T) callconv(.c) void {
            store(ptr, 0);
        }
    };
}

// Generic functions, for objects of other sizes or without natural alignment. They access single
// bytes, and `volatile` keeps LLVM from turning the loops into memcpy calls.

inline fn copy(dest: [*]volatile u8, src: [*]const volatile u8, size: usize) void {
    for (0..size) |i| dest[i] = src[i];
}

fn __atomic_load(size: usize, src: [*]const volatile u8, dest: [*]volatile u8, _: c_int) callconv(.c) void {
    const sr = maskInterrupts();
    defer restoreInterrupts(sr);
    copy(dest, src, size);
}

fn __atomic_store(size: usize, dest: [*]volatile u8, src: [*]const volatile u8, _: c_int) callconv(.c) void {
    const sr = maskInterrupts();
    defer restoreInterrupts(sr);
    copy(dest, src, size);
}

fn __atomic_exchange(size: usize, ptr: [*]volatile u8, val: [*]const volatile u8, old: [*]volatile u8, _: c_int) callconv(.c) void {
    const sr = maskInterrupts();
    defer restoreInterrupts(sr);
    copy(old, ptr, size);
    copy(ptr, val, size);
}

fn __atomic_compare_exchange(
    size: usize,
    ptr: [*]volatile u8,
    expected: [*]volatile u8,
    desired: [*]const volatile u8,
    _: c_int,
    _: c_int,
) callconv(.c) bool {
    const sr = maskInterrupts();
    defer restoreInterrupts(sr);
    for (0..size) |i| {
        if (ptr[i] != expected[i]) {
            copy(expected, ptr, size);
            return false;
        }
    }
    copy(ptr, desired, size);
    return true;
}

/// The generic functions keep interrupts off for as long as a byte-wise copy takes, so the sizes
/// that need them do not count as lock-free.
fn __atomic_is_lock_free(size: usize, ptr: usize) callconv(.c) bool {
    return switch (size) {
        1, 2, 4, 8 => ptr & (size - 1) == 0,
        else => false,
    };
}

fn __sync_synchronize() callconv(.c) void {
    asm volatile ("" ::: .{ .memory = true });
}

comptime {
    for (.{ u8, u16, u32, u64 }, .{ "_1", "_2", "_4", "_8" }) |T, n| {
        const f = Sized(T);
        symbol(&f.atomicLoad, "__atomic_load" ++ n);
        symbol(&f.atomicStore, "__atomic_store" ++ n);
        symbol(&f.atomicExchange, "__atomic_exchange" ++ n);
        symbol(&f.atomicCompareExchange, "__atomic_compare_exchange" ++ n);
        symbol(&f.syncValCompareAndSwap, "__sync_val_compare_and_swap" ++ n);
        symbol(&f.syncBoolCompareAndSwap, "__sync_bool_compare_and_swap" ++ n);
        symbol(&f.syncLockTestAndSet, "__sync_lock_test_and_set" ++ n);
        symbol(&f.syncLockRelease, "__sync_lock_release" ++ n);

        for (std.enums.values(Op)) |op| {
            const rmw = ReadModifyWrite(T, op);
            const name = @tagName(op);
            symbol(&rmw.syncFetchOp, "__sync_fetch_and_" ++ name ++ n);
            symbol(&rmw.syncOpFetch, "__sync_" ++ name ++ "_and_fetch" ++ n);
            symbol(&rmw.atomicFetchOp, "__atomic_fetch_" ++ name ++ n);
            symbol(&rmw.atomicOpFetch, "__atomic_" ++ name ++ "_fetch" ++ n);
        }
    }
    symbol(&__atomic_load, "__atomic_load");
    symbol(&__atomic_store, "__atomic_store");
    symbol(&__atomic_exchange, "__atomic_exchange");
    symbol(&__atomic_compare_exchange, "__atomic_compare_exchange");
    symbol(&__atomic_is_lock_free, "__atomic_is_lock_free");
    symbol(&__sync_synchronize, "__sync_synchronize");
}
