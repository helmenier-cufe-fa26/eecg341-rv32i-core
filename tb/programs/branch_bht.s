# ============================================================
# branch_bht.s - drive one branch through all BHT states
# Branch at "br" is NOT taken 4x (->00), then taken 4x
# (00>01>10>11>11), then NOT taken 3x (11>10>01>00).
# ============================================================
    addi x1, x0, 0          # outer counter
    addi x2, x0, 11         # total iterations
    addi x5, x0, 4          # phase boundary 1
    addi x6, x0, 8          # phase boundary 2
top:
    # decide x7 = value that makes "br" taken/not-taken
    # phase A (i<4): x7=0 (not taken), phase B (4<=i<8): x7=1 (taken), phase C: x7=0
    addi x7, x0, 0
    blt  x1, x5, skip       # i<4 -> keep x7=0
    bge  x1, x6, skip       # i>=8 -> keep x7=0
    addi x7, x0, 1
skip:
    bne  x7, x0, br_t       # <-- branch under test (same PC every iteration)
br_t:
    addi x1, x1, 1
    bne  x1, x2, top
    ebreak
