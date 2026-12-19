# Needs TLB_ENTRIES=4 (default): five pages force FIFO replacement.
# The only cache hit is the final VPN1 access: VPN4 aliases physical page 1 in the same set.
# EXPECT tlb_hits=2 tlb_misses=7 page_walks=7 tlb_replacements=3 cache_hits=1 cache_misses=8 cache_replacements=7
lw   x2, 0(x0)        # VPN0 miss
lui  x1, 1
lw   x2, 0(x1)        # VPN1 miss
lui  x1, 2
lw   x2, 0(x1)        # VPN2 miss
lui  x1, 3
lw   x2, 0(x1)        # VPN3 miss   (TLB full)
lui  x1, 4
lw   x2, 0(x1)        # VPN4 miss, evicts VPN0
lw   x2, 0(x0)        # VPN0 miss again (evicts VPN1)
lui  x1, 3
lw   x2, 0(x1)        # VPN3 hit
lui  x1, 4
lw   x2, 0(x1)        # VPN4 hit
lui  x1, 1
lw   x2, 0(x1)        # VPN1 miss (was evicted)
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
nop
nop
handler:

