# EXPECT exceptions=7
# Instruction-address-misaligned (cause 0) test. Run with TRAP_VECTOR=0x100.
#
# RV32I without the C extension: a taken JAL / JALR / conditional branch whose target
# has bit 1 set must trap with mcause=0 and mepc = the *jump's own PC*, and the jump must
# NOT write rd. JALR clears bit 0 of the target BEFORE the check, so an odd target whose
# bit 1 is clear is legal (case N1) while bit 1 set is not (case t3). A branch that is
# not taken never traps, whatever its offset (case N2).
#
# Each "word the old RTL used to fetch" / younger-instruction slot holds `addi x28, ...`;
# x28 must never be written, proving the squash and that no misaligned fetch is executed.
    addi x20, x0, 0         # trap counter (used by handler)
    addi x25, x0, 0         # handler scratch
    addi x5,  x0, 85        # sentinel: must survive the trapping JAL
    addi x6,  x0, 102       # sentinel: must survive the trapping JALR (with an older store)
    addi x8,  x0, 119       # sentinel: must survive JALR with odd immediate
    addi x21, x0, 1234      # data of the older store in t2

# t1: JAL to PC+10 (bit 1 set). rd=x5 must not be written.
    jal  x5, 10
    addi x28, x0, 1         # younger instruction, squashed
    addi x28, x0, 2         # word the unfixed RTL fetched (target rounded down)
r1:
    add  x10, x5, x0        # expect 85

# t2: JALR to base+18 with an OLDER STORE still in MEM when the jalr traps (must complete).
    auipc x7, 0
    sw   x21, 128(x0)
    jalr x6, x7, 18
    addi x28, x0, 3
    addi x28, x0, 4
r2:
    lw   x22, 128(x0)       # expect 1234 (older store completed)
    add  x11, x6, x0        # expect 102

# t3: JALR with odd immediate: (base+15)&~1 = base+14 -> bit 1 still set -> trap.
    auipc x7, 0
    jalr x8, x7, 15
    addi x28, x0, 5
    addi x28, x0, 6
r3:
    add  x12, x8, x0        # expect 119

# t4: rd == rs1. x9 must keep its old value because the write is suppressed.
    auipc x9, 0
    add  x13, x9, x0        # copy
    jalr x9, x9, 14
    addi x28, x0, 7
r4:
    sub  x14, x9, x13       # expect 0

# t5: rd = x0 (the "ret with a corrupt return address" shape) still traps.
    auipc x7, 0
    jalr x0, x7, 10
    addi x28, x0, 8
r5:
    addi x23, x0, 5         # marker: execution resumed here

# t6: taken BEQ to PC+10. First execution is also a BHT mispredict (predicted not-taken):
#     the trap must win over the mispredict redirect.
    beq  x0, x0, 10
    addi x28, x0, 10
    addi x28, x0, 11
r6:
    addi x24, x0, 6

# t7: taken BLTU to PC+6.
    addi x15, x0, 1
    bltu x0, x15, 6
    addi x28, x0, 12
r7:
    addi x26, x0, 7

# N2: NOT-taken branch with a misaligned offset: no trap, falls through.
    bne  x0, x0, 10
    addi x16, x0, 21        # must retire

# N1: JALR whose odd target is aligned once bit 0 is cleared: legal, no trap, rd written.
    auipc x7, 0
    jalr x13, x7, 13        # target (base+13)&~1 = base+12; rd = base+8
    addi x28, x0, 13        # skipped
    addi x17, x0, 33        # jump target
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
handler:
    addi x20, x20, 1
    addi x25, x0, 1
    beq  x20, x25, r1
    addi x25, x0, 2
    beq  x20, x25, r2
    addi x25, x0, 3
    beq  x20, x25, r3
    addi x25, x0, 4
    beq  x20, x25, r4
    addi x25, x0, 5
    beq  x20, x25, r5
    addi x25, x0, 6
    beq  x20, x25, r6
    addi x25, x0, 7
    beq  x20, x25, r7
    ebreak
