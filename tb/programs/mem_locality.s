# EXPECT cache_hits=30 cache_misses=2 tlb_hits=31 tlb_misses=1 page_walks=1 cache_read_miss=2 cache_line_fills=2
# Spatial/temporal locality: 4 passes over 32 bytes (two 16-byte lines).
    addi x1, x0, 512        # base 0x200
    addi x4, x0, 4          # passes
outer:
    addi x5, x1, 0
    addi x6, x0, 8          # words per pass
inner:
    lw   x7, 0(x5)
    addi x5, x5, 4
    addi x6, x6, -1
    bne  x6, x0, inner
    addi x4, x4, -1
    bne  x4, x0, outer
    ebreak
