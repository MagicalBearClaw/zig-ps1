const std = @import("std");
const Type = @import("../../Type.zig");
const Zcu = @import("../../Zcu.zig");
const assert = std.debug.assert;

pub const Class = union(enum) {
    memory,
    byval,
    i32_array: u8,
    i64_array: u8,
};

pub const Context = enum { ret, arg };

pub fn classifyType(ty: Type, zcu: *Zcu, ctx: Context) Class {
    const target = zcu.getTarget();
    std.debug.assert(ty.hasRuntimeBits(zcu));

    const max_direct_size = target.ptrBitWidth() * 2;
    switch (ty.zigTypeTag(zcu)) {
        .@"struct" => {
            if (ty.containerLayout(zcu) == .@"packed") {
                if (ty.bitSize(zcu) > max_direct_size) return .memory;
                return .byval;
            }
            return classifyAggregate(ty, zcu, ctx, max_direct_size);
        },
        .@"union" => {
            if (ty.containerLayout(zcu) == .@"packed") {
                if (ty.bitSize(zcu) > max_direct_size) return .memory;
                return .byval;
            }
            return classifyAggregate(ty, zcu, ctx, max_direct_size);
        },
        .bool => return .byval,
        .float => return switch (ty.floatBits(target)) {
            else => unreachable,
            16, 32, 64 => .byval,
            80, 128 => switch (max_direct_size) {
                else => unreachable,
                64 => .memory,
            },
        },
        .int, .@"enum", .error_set => {
            return .byval;
        },
        .vector => {
            const elem_type = ty.childType(zcu);
            switch (elem_type.zigTypeTag(zcu)) {
                .bool, .int => {
                    const bit_size = ty.bitSize(zcu);
                    if (ctx == .ret and bit_size > 128) return .memory;
                    if (bit_size > 512) return .memory;
                    // TODO: byval vector arguments with non power of 2 size need inreg attribute
                    return .byval;
                },
                .float => return .memory,
                else => unreachable,
            }
        },
        .optional => {
            std.debug.assert(ty.isPtrLikeOptional(zcu));
            return .byval;
        },
        .pointer => {
            std.debug.assert(!ty.isSlice(zcu));
            return .byval;
        },
        .error_union,
        .frame,
        .@"anyframe",
        .noreturn,
        .void,
        .type,
        .comptime_float,
        .comptime_int,
        .undefined,
        .null,
        .@"fn",
        .@"opaque",
        .spirv,
        .enum_literal,
        .array,
        => unreachable,
    }
}

/// o32 returns every C struct and union in memory, and passes them as if they
/// were copied to the argument area, whose first four words are in registers.
fn classifyAggregate(ty: Type, zcu: *Zcu, ctx: Context, max_direct_size: u64) Class {
    if (ctx == .ret) return .memory;
    const bit_size = ty.abiSize(zcu) * 8;
    if (bit_size > max_direct_size) return .memory;
    // An aggregate with 8-byte alignment starts at an even register, or at a
    // multiple of 8 on the stack. LLVM does that for an i64.
    if (ty.abiAlignment(zcu).compareStrict(.gt, .@"4")) return .{ .i64_array = 1 };
    // TODO: for bit_size <= 32 using byval is more correct, but that needs inreg argument attribute
    return .{ .i32_array = @intCast(std.mem.alignForward(u64, bit_size, 32) / 32) };
}
