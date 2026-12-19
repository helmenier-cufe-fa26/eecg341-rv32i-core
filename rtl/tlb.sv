// ============================================================
// tlb.sv — Small fully-associative data TLB with FIFO replacement.
// Default: 8 entries, 4 KiB pages, 20-bit VPN/PPN.
// Permission bits are stored with each translation.
// ============================================================
module tlb #(
    parameter int ENTRIES   = 8,
    parameter int PAGE_BITS = 12
) (
    input  logic                    clk,
    input  logic                    rst_n,

    input  logic                    lookup_valid,
    input  logic [31:0]             vaddr,
    input  logic                    lookup_write,
    output logic                    tlb_hit,
    output logic [31:0]             paddr,
    output logic                    permission_fault,

    input  logic                    refill_en,
    input  logic [31-PAGE_BITS:0]   refill_vpn,
    input  logic [31-PAGE_BITS:0]   refill_ppn,
    input  logic                    refill_read,
    input  logic                    refill_write,

    output logic [31:0]             hit_count,
    output logic [31:0]             miss_count
);

  localparam int VPN_W = 32 - PAGE_BITS;
  localparam int PTR_W = (ENTRIES <= 1) ? 1 : $clog2(ENTRIES);

  logic                    valid_array [0:ENTRIES-1];
  logic [VPN_W-1:0]        vpn_array   [0:ENTRIES-1];
  logic [VPN_W-1:0]        ppn_array   [0:ENTRIES-1];
  logic                    read_array  [0:ENTRIES-1];
  logic                    write_array [0:ENTRIES-1];

  logic [PTR_W-1:0] fifo_ptr;
  integer hit_index;

  always_comb begin
    tlb_hit          = 1'b0;
    permission_fault = 1'b0;
    paddr            = vaddr;
    hit_index        = -1;

    for (int i = 0; i < ENTRIES; i++) begin
      if (lookup_valid && valid_array[i] &&
          (vpn_array[i] == vaddr[31:PAGE_BITS])) begin
        tlb_hit   = 1'b1;
        hit_index = i;
      end
    end

    if (tlb_hit) begin
      paddr = {ppn_array[hit_index], vaddr[PAGE_BITS-1:0]};
      permission_fault = lookup_write ? !write_array[hit_index]
                                      : !read_array[hit_index];
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    integer target_index;
    logic found_match;
    if (!rst_n) begin
      fifo_ptr  <= '0;
      hit_count <= 32'd0;
      miss_count <= 32'd0;
      for (int i = 0; i < ENTRIES; i++) begin
        valid_array[i] <= 1'b0;
        vpn_array[i]   <= '0;
        ppn_array[i]   <= '0;
        read_array[i]  <= 1'b0;
        write_array[i] <= 1'b0;
      end
    end else begin
      if (lookup_valid) begin
        if (tlb_hit) hit_count <= hit_count + 32'd1;
        else         miss_count <= miss_count + 32'd1;
      end

      if (refill_en) begin
        target_index = -1;
        found_match  = 1'b0;

        for (int i = 0; i < ENTRIES; i++) begin
          if (valid_array[i] && vpn_array[i] == refill_vpn) begin
            target_index = i;
            found_match  = 1'b1;
          end
        end

        if (!found_match) begin
          target_index = int'(fifo_ptr);
          if (int'(fifo_ptr) == (ENTRIES-1)) fifo_ptr <= '0;
          else                               fifo_ptr <= fifo_ptr + 1'b1;
        end

        valid_array[target_index] <= 1'b1;
        vpn_array[target_index]   <= refill_vpn;
        ppn_array[target_index]   <= refill_ppn;
        read_array[target_index]  <= refill_read;
        write_array[target_index] <= refill_write;
      end
    end
  end

  // ================= Member 3: assertions & coverage =================
`ifndef SYNTHESIS
  logic [31:0] prev_hit_q, prev_miss_q;
  logic        dup_vpn, prev_lookup_q;
  int cov_refill, cov_replacement, cov_update_existing, cov_perm_fault;

  always_comb begin
    dup_vpn = 1'b0;
    for (int i = 0; i < ENTRIES; i++)
      for (int j = i + 1; j < ENTRIES; j++)
        if (valid_array[i] && valid_array[j] && vpn_array[i] == vpn_array[j])
          dup_vpn = 1'b1;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      prev_hit_q <= 32'd0; prev_miss_q <= 32'd0; prev_lookup_q <= 1'b0;
      cov_refill <= 0; cov_replacement <= 0; cov_update_existing <= 0; cov_perm_fault <= 0;
    end else begin
      prev_hit_q <= hit_count; prev_miss_q <= miss_count; prev_lookup_q <= lookup_valid;

      // T1: no two valid entries hold the same VPN (so a lookup has one match).
      assert (!dup_vpn) else $error("T1: duplicate VPN in TLB");
      // T2: counters advance only on a lookup, by exactly one hit or one miss.
      assert ((hit_count - prev_hit_q) + (miss_count - prev_miss_q) <= 32'd1)
        else $error("T2: multiple TLB counts in one cycle");
      assert (prev_lookup_q || (hit_count == prev_hit_q && miss_count == prev_miss_q))
        else $error("T2: counter moved without a lookup in the previous cycle");
      // T3: a permission fault is only reported for a hit.
      assert (!permission_fault || tlb_hit)
        else $error("T3: permission fault without a TLB hit");
      // T4: a hit translation preserves the page offset and uses the stored PPN.
      assert (!tlb_hit || (paddr[PAGE_BITS-1:0] == vaddr[PAGE_BITS-1:0] &&
                           paddr[31:PAGE_BITS] == ppn_array[hit_index]))
        else $error("T4: wrong translation on TLB hit");
      // T5: FIFO pointer stays inside the array.
      assert (int'(fifo_ptr) < ENTRIES) else $error("T5: FIFO pointer out of range");

      // ---- coverage ----
      if (refill_en) begin
        cov_refill <= cov_refill + 1;
        begin
          logic present;
          present = 1'b0;
          for (int i = 0; i < ENTRIES; i++)
            if (valid_array[i] && vpn_array[i] == refill_vpn) present = 1'b1;
          if (present) cov_update_existing <= cov_update_existing + 1;
          else if (valid_array[fifo_ptr]) cov_replacement <= cov_replacement + 1;
        end
      end
      if (permission_fault) cov_perm_fault <= cov_perm_fault + 1;
    end
  end

  final begin
    $display("COVERAGE_TLB refills=%0d replacements=%0d perm_faults=%0d entries=%0d",
             cov_refill, cov_replacement, cov_perm_fault, ENTRIES);
  end
`endif

endmodule : tlb
