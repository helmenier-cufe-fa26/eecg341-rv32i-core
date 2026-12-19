# ============================================================
# branch_all.s - all six branches, taken and not-taken
# ============================================================
    addi x1, x0, 5
    addi x2, x0, 5
    addi x3, x0, -3
    addi x10, x0, 0

    beq  x1, x2, t_beq        # taken
    addi x10, x10, 100        # skipped
t_beq:
    beq  x1, x3, bad1         # not taken
    addi x10, x10, 1

    bne  x1, x3, t_bne        # taken
    addi x10, x10, 100        # skipped
t_bne:
    bne  x1, x2, bad1         # not taken
    addi x10, x10, 1

    blt  x3, x1, t_blt        # taken (-3 < 5 signed)
    addi x10, x10, 100        # skipped
t_blt:
    blt  x1, x3, bad1         # not taken
    addi x10, x10, 1

    bge  x1, x3, t_bge        # taken (5 >= -3 signed)
    addi x10, x10, 100        # skipped
t_bge:
    bge  x3, x1, bad1         # not taken
    addi x10, x10, 1

    bltu x1, x3, t_bltu       # taken (5 < 0xFFFFFFFD unsigned)
    addi x10, x10, 100        # skipped
t_bltu:
    bltu x3, x1, bad1         # not taken
    addi x10, x10, 1

    bgeu x3, x1, t_bgeu       # taken (0xFFFFFFFD >= 5 unsigned)
    addi x10, x10, 100        # skipped
t_bgeu:
    bgeu x1, x3, bad1         # not taken
    addi x10, x10, 1

    sw   x10, 8(x0)           # expect x10 = 6
    ebreak
bad1:
    addi x10, x0, -1
    ebreak

