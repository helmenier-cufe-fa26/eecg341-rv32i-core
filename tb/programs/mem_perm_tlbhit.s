# Permission violation detected by a TLB hit.
# EXPECT tlb_hits=1 tlb_misses=1 page_walks=1 mmu_fault_perm_tlbhit=1 mmu_store_faults=1 cache_misses=1 cache_hits=0 exceptions=1
lui  x1, 4            # 0x4000 = read-only alias of physical page 1
lw   x2, 0(x1)        # load OK: TLB miss + walk + refill (read-only entry)
addi x3, x0, 77
sw   x3, 4(x1)        # TLB HIT but write permission missing -> cause 15
addi x4, x0, 99       # must be squashed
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
