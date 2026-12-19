# EXPECT exceptions=9
# Nine exceptions of different kinds in one run; the handler counts them in x20 and
# resumes the program after the faulting instruction. run_test.py checks every
# (pc, cause) pair against the golden model.
    addi x20, x0, 0
    addi x1, x0, 256        # aligned base
    addi x9, x0, 41
    sw   x9, 0(x1)          # older store that must complete
    ecall                   # #1 cause 11
r1:
    .word 0x40311293  # #2 cause 2 : SLLI with bad funct7
r2:
    .word 0x02315313  # #3 cause 2 : shift with bad funct7
r3:
    lw   x2, 2(x1)          # #4 cause 4 : misaligned load
r4:
    sh   x9, 1(x1)          # #5 cause 6 : misaligned store
r5:
    lui  x3, 5
    lw   x4, 0(x3)          # #6 cause 13: invalid page
r6:
    sw   x9, 0(x3)          # #7 cause 15: invalid page
r7:
    lui  x3, 4
    lw   x4, 0(x3)          # read-only alias: legal load
    sw   x9, 0(x3)          # #8 cause 15: write to read-only page (TLB hit)
r8:
    lw   x6, 768(x0)        # cache miss in MEM ...
    ecall                   # #9 cause 11 while the miss is in flight: the older load must complete
r9:
    lw   x7, 0(x1)          # normal access after all recoveries
    ebreak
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
handler:
    addi x20, x20, 1
    addi x21, x0, 1
    beq  x20, x21, r1
    addi x21, x0, 2
    beq  x20, x21, r2
    addi x21, x0, 3
    beq  x20, x21, r3
    addi x21, x0, 4
    beq  x20, x21, r4
    addi x21, x0, 5
    beq  x20, x21, r5
    addi x21, x0, 6
    beq  x20, x21, r6
    addi x21, x0, 7
    beq  x20, x21, r7
    addi x21, x0, 8
    beq  x20, x21, r8
    addi x21, x0, 9
    beq  x20, x21, r9
    ebreak
