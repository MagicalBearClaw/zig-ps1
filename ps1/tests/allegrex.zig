// FLAGS: -mcpu=allegrex
//
// The PSP's allegrex has no conditional traps either. LLVM has no such CPU, so
// Zig passes it as features, and `notraps` must be one of them.
// CHECK-LABEL: <divide>:
// CHECK-NOT:   teq
// CHECK:       break 0x7
// CHECK-NOT:   teq
// CHECK:       mflo

export fn divide(a: i32, b: i32) i32 {
    @setRuntimeSafety(false);
    return @divTrunc(a, b);
}
