# Address translation: virtual page 4 reads the data written through virtual page 1.
# EXPECT cache_hits=3 cache_misses=1 tlb_hits=2 tlb_misses=2 page_walks=2 exceptions=0
lui  x1, 1            # 0x1000 (VPN 1, read/write)
addi x1, x1, 16       # 0x1010
addi x2, x0, 85
sw   x2, 0(x1)        # miss + walk
lui  x3, 4
addi x3, x3, 16       # 0x4010 -> same physical word through the read-only alias
lw   x4, 0(x3)        # TLB miss/walk, but CACHE HIT (physical address matches)
lb   x5, 0(x3)        # TLB hit, cache hit
lhu  x6, 0(x3)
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
nop
nop
nop
nop
nop
nop
nop
handler:

