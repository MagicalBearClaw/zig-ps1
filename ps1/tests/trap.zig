// The R3000A has no trap instruction; @trap is a plain break.
// CHECK-LABEL: <stop>:
// CHECK-NEXT:  break
// CHECK-NOT:   j 0x

export fn stop() noreturn {
    @trap();
}
