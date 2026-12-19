# Exception-directed test. Run with TRAP_VECTOR=0x100.
addi x1, x0, 1
addi x2, x0, 77
sw   x2, 0(x1)         # Store address misaligned: cause 6
addi x3, x0, 99       # Must be squashed
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
nop
handler: addi x10, x0, 6  # Marker proving handler was reached
         ebreak
