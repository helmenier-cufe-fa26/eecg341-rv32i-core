# Store to an unmapped virtual page.
# EXPECT mmu_fault_invalid=1 mmu_store_faults=1 cache_misses=0 exceptions=1
lui  x1, 6            # VPN 6 unmapped
addi x2, x0, 77
sw   x2, 0(x1)        # store page fault: cause 15
addi x3, x0, 99       # must be squashed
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
handler:
addi x10, x0, 15
ebreak
