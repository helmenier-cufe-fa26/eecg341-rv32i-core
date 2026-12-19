# EXPECT cache_hits=0 cache_misses=8 cache_replacements=7 tlb_hits=7 tlb_misses=1
# EXPECT[2way] cache_hits=6 cache_misses=2 cache_replacements=0 cache_way1_hits=3
# 0x000 and 0x100 map to the same cache set (16 sets x 16 B). Direct-mapped thrashes,
# a 2-way cache keeps both lines. A and B hold DIFFERENT data so that returning the
# wrong way would be visible in the retirement trace.
    addi x1, x0, 256        # 0x100
    addi x5, x0, 17         # 0x11
    addi x6, x0, 34         # 0x22
    sw   x5, 0(x0)          # A  (write-allocate)
    sw   x6, 0(x1)          # B
    lw   x2, 0(x0)          # A -> 0x11
    lw   x3, 0(x1)          # B -> 0x22
    lw   x2, 0(x0)          # A
    lw   x3, 0(x1)          # B
    lw   x2, 0(x0)          # A
    lw   x3, 0(x1)          # B
    ebreak
