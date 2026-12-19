# Permission violation detected during the page walk; memory must stay unmodified.
# EXPECT mmu_fault_perm_walk=1 mmu_store_faults=1 tlb_misses=2 tlb_hits=0 page_walks=2 cache_misses=1 cache_hits=0 exceptions=1
lui  x1, 4            # 0x4000 read-only alias of physical page 1
addi x2, x0, 119
sw   x2, 0(x1)        # first access is a store: walk finds read-only PTE -> cause 15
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
nop
handler:
lui  x9, 1            # physical page 1 through its normal RW mapping
lw   x11, 0(x9)       # must still be 0: the faulting store never reached memory
addi x10, x0, 15
ebreak
