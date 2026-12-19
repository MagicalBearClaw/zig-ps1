// The r3000a CPU reaches LLVM: hazards are filled, division has no conditional
// trap, and floating point is soft. The LLVM fork tests the hazards in detail
// (llvm/test/CodeGen/Mips/ps1); this checks that Zig asks for them.
//
// LLVM emits these functions last to first, so the checks run bottom to top:
// CHECK-LABEL: <loadLoad>:
// CHECK:       lw [[P:\$[0-9a-z]+]], 0x0($4)
// CHECK-NEXT:  nop
// CHECK-NEXT:  lw ${{[0-9a-z]+}}, 0x0([[P]])
//
// A GTE read has a load delay too, also out of inline assembly.
// CHECK-LABEL: <readGte>:
// CHECK:       mfc2 [[G:\$[0-9a-z]+]], $9
// CHECK-NEXT:  nop
// CHECK-NEXT:  addiu ${{[0-9a-z]+}}, [[G]], 0x1
//
// Two instructions separate mflo from the next mult.
// CHECK-LABEL: <mulMul>:
// CHECK:       mflo
// CHECK-NEXT:  nop
// CHECK-NEXT:  nop
// CHECK-NEXT:  mult
//
// MIPS I has no teq: division by zero runs `break 7`.
// CHECK-LABEL: <divide>:
// CHECK-NOT:   teq
// CHECK:       bnez $5,
// CHECK-NEXT:  div $zero, $4, $5
// CHECK-NEXT:  break 0x7
// CHECK-NOT:   teq
// CHECK:       mflo
//
// CHECK-LABEL: <addFloat>:
// CHECK-NOT:   add.s
// CHECK:       R_MIPS_26 __addsf3

export fn addFloat(a: f32, b: f32) f32 {
    return a + b;
}

export fn divide(a: i32, b: i32) i32 {
    @setRuntimeSafety(false);
    return @divTrunc(a, b);
}

export fn mulMul(a: u32, b: u32, c: u32) u32 {
    return a *% b *% c;
}

export fn readGte() u32 {
    const sxy = asm volatile ("mfc2 %[r], $9"
        : [r] "=r" (-> u32),
    );
    // The multiply keeps the addition out of the return's delay slot, where the
    // jump itself would fill the load delay.
    const next = sxy +% 1;
    return next *% next;
}

export fn loadLoad(p: *const *const u32) u32 {
    return p.*.*;
}
