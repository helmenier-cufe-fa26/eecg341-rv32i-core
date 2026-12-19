# EXPECT cache_hits=7 cache_misses=2 tlb_hits=8 tlb_misses=1 page_walks=1 exceptions=0
# Memory hierarchy test: page translation, cache allocate, hits, and byte lanes.
# Expected: data cache fills on first access to each line; repeat accesses hit.
# TLB sees an initial miss/page walk and then hits for the same virtual page.

    addi x1, x0, 256       # Base address 0x100 (VPN 0, aligned)
    addi x2, x0, 85        # 0x00000055
    sw   x2, 0(x1)         # Cold line: TLB miss + page walk + cache miss
    lw   x3, 0(x1)         # Cache hit; x3 = 0x55
    lw   x4, 0(x1)         # Cache hit; x4 = 0x55
    addi x5, x0, 127
    sb   x5, 1(x1)         # Byte-lane update within the same cache line
    lbu  x6, 1(x1)         # Unsigned byte load; x6 = 0x7F
    sh   x2, 2(x1)         # Halfword update within the same cache line
    lhu  x7, 2(x1)         # Unsigned halfword load; x7 = 0x55
    sw   x2, 16(x1)        # New cache line miss
    lw   x8, 16(x1)        # Cache hit; x8 = 0x55
    ebreak
