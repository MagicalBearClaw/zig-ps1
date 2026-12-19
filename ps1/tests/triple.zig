// Zig's psx target is LLVM's mipsel-sony-psx: MIPS I, o32 and soft float.
// DUMP: llvm-readobj -h -S -A
//
// No EF_MIPS_CPIC: PS1 objects are not abicalls code. GNU ld warns about each
// library member it links with an object that is.
// CHECK:      Flags [
// CHECK-NEXT: EF_MIPS_ABI_O32
// CHECK-NEXT: EF_MIPS_NOREORDER
// CHECK-NEXT: ]
//
// Only for that triple, .reginfo takes no space in the program.
// CHECK:      Name: .reginfo
// CHECK-NEXT: Type: SHT_MIPS_REGINFO
// CHECK-NEXT: Flags [ (0x0)
//
// CHECK:      ISA: MIPS1
// CHECK:      FP ABI: Soft float

export fn f() void {}
