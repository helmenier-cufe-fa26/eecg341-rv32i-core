    addi x1, x0, 5
    addi x2, x0, 7
    lui  x7, 0x12345
    nop
    nop
    nop
    add  x3, x1, x2
    sub  x4, x2, x1
    and  x5, x1, x2
    or   x6, x1, x2
    nop
    nop
    nop
    sw   x3, 0(x0)
    sw   x7, 4(x0)
    nop
    nop
    nop
    lw   x8, 0(x0)
    lw   x9, 4(x0)
    nop
    nop
    nop
    ebreak
