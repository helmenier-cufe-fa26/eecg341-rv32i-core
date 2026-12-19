# ============================================================
# branch_perf.s - nested loops for predictor comparison
# Inner loop runs 10x, outer runs 8x -> 80 inner iterations
# x3 accumulates 80
# ============================================================
    addi x1, x0, 0          # outer i = 0
    addi x2, x0, 8          # outer limit
    addi x3, x0, 0          # sum
outer:
    addi x4, x0, 0          # inner j = 0
    addi x5, x0, 10         # inner limit
inner:
    addi x3, x3, 1          # sum++
    addi x4, x4, 1          # j++
    bne  x4, x5, inner      # inner loop branch
    addi x1, x1, 1          # i++
    bne  x1, x2, outer      # outer loop branch
    sw   x3, 0(x0)          # mem[0] = 80
    ebreak
