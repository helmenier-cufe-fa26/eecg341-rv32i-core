    addi x1, x0, 42
    sw   x1, 0(x0)
    lw   x2, 0(x0)
    add  x3, x2, x2
    lw   x2, 0(x0)
    sw   x2, 4(x0)
    lw   x4, 4(x0)
    addi x6, x4, 1
    ebreak
