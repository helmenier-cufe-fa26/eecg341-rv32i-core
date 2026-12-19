// ============================================================
// mem_stage.sv — Data TLB, single-level page walker, D-cache,
// and backing byte-addressed memory.
//
// Simulation page table (single level, direct-indexed by VPN):
//   * 4 KiB pages (PAGE_BITS=12)
//   * VPN 0..3 -> PPN 0..3, identity, read/write
//   * VPN 4    -> PPN 1,    READ-ONLY alias of physical page 1
//                (makes real translation and permission faults testable)
//   * Every other VPN is invalid -> page fault.
//   Fault causes: 13 = load page fault, 15 = store/AMO page fault
//   (both invalid-mapping and permission violations, per RISC-V).
//
// Build option +define+NO_MEMHIER replaces TLB + page walker + cache by an
// ideal single-cycle memory; it is the baseline for the CPI comparison.
// ============================================================
module mem_stage #(
    parameter int DMEM_BYTES = 16384,
    parameter int PAGE_BITS  = 12,
    parameter int PT_ENTRIES = DMEM_BYTES / (1 << PAGE_BITS) + 1, // + read-only alias page
    parameter int CACHE_SETS = 16,
    parameter int CACHE_BLOCK_BYTES = 16,
    parameter int CACHE_ASSOC = 1,
    parameter int TLB_ENTRIES = 8
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        abort,
    input  logic        valid,
    input  rv32i_pkg::ctrl_t ctrl,
    input  logic [31:0] alu_result,   // Virtual byte address
    input  logic [31:0] store_data,
    output logic [31:0] mem_rdata,
    output logic        mem_ready,
    output logic        mem_fault_valid,
    output logic [31:0] mem_fault_cause,
    output logic [31:0] cache_hit_count,
    output logic [31:0] cache_miss_count,
    output logic [31:0] tlb_hit_count,
    output logic [31:0] tlb_miss_count,
    output logic [31:0] page_walk_count
);

`ifdef NO_MEMHIER
  // ---------------- Ideal memory baseline (no TLB / cache) ----------------
  logic [31:0] ideal_rdata;
  dmem #(.BYTES(DMEM_BYTES)) ideal_dmem_inst (
      .clk         (clk),
      .addr        (alu_result),
      .wdata       (store_data),
      .we          (valid && ctrl.mem_write),
      .size        (ctrl.mem_size),
      .is_unsigned (ctrl.mem_unsigned),
      .rdata       (ideal_rdata)
  );
  assign mem_rdata        = ideal_rdata;
  assign mem_ready        = 1'b1;
  assign mem_fault_valid  = 1'b0;
  assign mem_fault_cause  = 32'd0;
  assign cache_hit_count  = 32'd0;
  assign cache_miss_count = 32'd0;
  assign tlb_hit_count    = 32'd0;
  assign tlb_miss_count   = 32'd0;
  assign page_walk_count  = 32'd0;
`else
  localparam int VPN_W = 32 - PAGE_BITS;
  localparam int PHYS_PAGES = DMEM_BYTES / (1 << PAGE_BITS);
  localparam int PT_INDEX_W = (PT_ENTRIES <= 1) ? 1 : $clog2(PT_ENTRIES);

  typedef enum logic [2:0] {M_IDLE, M_WALK, M_CACHE, M_RESP, M_FAULT} mem_state_e;
  mem_state_e state_q;

  logic [31:0] req_vaddr_q, req_store_data_q;
  logic [1:0]  req_size_q;
  logic        req_write_q, req_unsigned_q;
  logic [31:0] translated_addr_q;
  logic [31:0] response_data_q;

  // Single-level page-table entries. This small table models the
  // page-table storage for the 16 KiB physical data-memory window.
  logic                    pte_valid [0:PT_ENTRIES-1];
  logic [VPN_W-1:0]         pte_vpn   [0:PT_ENTRIES-1];
  logic [VPN_W-1:0]         pte_ppn   [0:PT_ENTRIES-1];
  logic                    pte_read  [0:PT_ENTRIES-1];
  logic                    pte_write [0:PT_ENTRIES-1];

  logic tlb_lookup_valid, tlb_hit, tlb_perm_fault;
  logic [31:0] tlb_paddr;
  logic tlb_refill_en, tlb_refill_read, tlb_refill_write;
  logic [VPN_W-1:0] tlb_refill_vpn, tlb_refill_ppn;
  integer pte_index;
  logic pte_match, pte_permission_ok;
  logic [VPN_W-1:0] pte_lookup_vpn;

  logic cache_req_valid, cache_resp_ready;
  logic [31:0] cache_resp_rdata;
  logic backing_req_valid, backing_req_we;
  logic [31:0] backing_req_addr, backing_req_wdata, backing_resp_rdata;
  logic [1:0] backing_req_size;

  logic mem_operation;
  assign mem_operation = valid && (ctrl.mem_read || ctrl.mem_write);

  // A lookup is issued once, on the cycle that the MEM request is
  // first accepted into this stage.
  assign tlb_lookup_valid = (state_q == M_IDLE) && mem_operation;

  tlb #(.ENTRIES(TLB_ENTRIES), .PAGE_BITS(PAGE_BITS)) tlb_inst (
      .clk              (clk),
      .rst_n            (rst_n),
      .lookup_valid     (tlb_lookup_valid),
      .vaddr            (alu_result),
      .lookup_write     (ctrl.mem_write),
      .tlb_hit          (tlb_hit),
      .paddr            (tlb_paddr),
      .permission_fault (tlb_perm_fault),
      .refill_en        (tlb_refill_en),
      .refill_vpn       (tlb_refill_vpn),
      .refill_ppn       (tlb_refill_ppn),
      .refill_read      (tlb_refill_read),
      .refill_write     (tlb_refill_write),
      .hit_count        (tlb_hit_count),
      .miss_count       (tlb_miss_count)
  );

  always_comb begin
    pte_lookup_vpn = req_vaddr_q[31:PAGE_BITS];
    pte_index = int'(pte_lookup_vpn[PT_INDEX_W-1:0]);
    pte_match = 1'b0;
    pte_permission_ok = 1'b0;

    if ((state_q == M_WALK) && (pte_index < PT_ENTRIES)) begin
      pte_match = pte_valid[pte_index] && (pte_vpn[pte_index] == pte_lookup_vpn);
      if (req_write_q) pte_permission_ok = pte_write[pte_index];
      else             pte_permission_ok = pte_read[pte_index];
    end

    tlb_refill_en    = (state_q == M_WALK) && pte_match && pte_permission_ok;
    tlb_refill_vpn   = pte_lookup_vpn;
    tlb_refill_ppn   = (pte_index < PT_ENTRIES) ? pte_ppn[pte_index] : '0;
    tlb_refill_read  = (pte_index < PT_ENTRIES) ? pte_read[pte_index] : 1'b0;
    tlb_refill_write = (pte_index < PT_ENTRIES) ? pte_write[pte_index] : 1'b0;
  end

  cache #(
      .NUM_SETS   (CACHE_SETS),
      .BLOCK_SIZE (CACHE_BLOCK_BYTES),
      .ASSOC      (CACHE_ASSOC)
  ) dcache_inst (
      .clk             (clk),
      .rst_n           (rst_n),
      .req_valid       (cache_req_valid),
      .req_we          (req_write_q),
      .req_addr        (translated_addr_q),
      .req_wdata       (req_store_data_q),
      .req_size        (req_size_q),
      .req_unsigned    (req_unsigned_q),
      .resp_rdata      (cache_resp_rdata),
      .resp_ready      (cache_resp_ready),
      .mem_req_valid   (backing_req_valid),
      .mem_req_we      (backing_req_we),
      .mem_req_addr    (backing_req_addr),
      .mem_req_wdata   (backing_req_wdata),
      .mem_req_size    (backing_req_size),
      .mem_resp_rdata  (backing_resp_rdata),
      .mem_resp_ready  (1'b1),
      .hit_count       (cache_hit_count),
      .miss_count      (cache_miss_count)
  );

  dmem #(.BYTES(DMEM_BYTES)) backing_dmem_inst (
      .clk         (clk),
      .addr        (backing_req_addr),
      .wdata       (backing_req_wdata),
      .we          (backing_req_valid && backing_req_we),
      .size        (backing_req_size),
      .is_unsigned (1'b1),
      .rdata       (backing_resp_rdata)
  );

  always_comb begin
    cache_req_valid = (state_q == M_CACHE);
    mem_ready       = (state_q == M_RESP);
    mem_rdata       = response_data_q;
    mem_fault_valid = (state_q == M_FAULT);
    mem_fault_cause = req_write_q ? 32'd15 : 32'd13; // store/load page fault
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q            <= M_IDLE;
      req_vaddr_q        <= 32'd0;
      req_store_data_q   <= 32'd0;
      req_size_q         <= 2'b10;
      req_write_q        <= 1'b0;
      req_unsigned_q     <= 1'b0;
      translated_addr_q  <= 32'd0;
      response_data_q    <= 32'd0;
      page_walk_count    <= 32'd0;
      // VPN 0..PHYS_PAGES-1: identity, RW. Remaining entries: read-only
      // alias of physical page 1 (VPN PHYS_PAGES -> PPN 1).
      for (int i = 0; i < PT_ENTRIES; i++) begin
        pte_valid[i] <= 1'b1;
        pte_vpn[i]   <= VPN_W'(i);
        pte_ppn[i]   <= (i < PHYS_PAGES) ? VPN_W'(i) : VPN_W'(1);
        pte_read[i]  <= 1'b1;
        pte_write[i] <= (i < PHYS_PAGES);
      end
    end else if (abort) begin
      state_q <= M_IDLE;
    end else begin
      unique case (state_q)
        M_IDLE: begin
          if (mem_operation) begin
            req_vaddr_q      <= alu_result;
            req_store_data_q <= store_data;
            req_size_q       <= ctrl.mem_size;
            req_write_q      <= ctrl.mem_write;
            req_unsigned_q   <= ctrl.mem_unsigned;
            if (tlb_hit && !tlb_perm_fault) begin
              translated_addr_q <= tlb_paddr;
              state_q <= M_CACHE;
            end else if (tlb_hit && tlb_perm_fault) begin
              state_q <= M_FAULT;
            end else begin
              state_q <= M_WALK;
            end
          end
        end

        M_WALK: begin
          page_walk_count <= page_walk_count + 32'd1;
          if (pte_match && pte_permission_ok) begin
            translated_addr_q <= {pte_ppn[pte_index], req_vaddr_q[PAGE_BITS-1:0]};
            state_q <= M_CACHE;
          end else begin
            state_q <= M_FAULT;
          end
        end

        M_CACHE: begin
          if (cache_resp_ready) begin
            response_data_q <= cache_resp_rdata;
            state_q <= M_RESP;
          end
        end

        M_RESP: state_q <= M_IDLE;
        M_FAULT: state_q <= M_IDLE;
        default: state_q <= M_IDLE;
      endcase
    end
  end

  initial begin
    if (PT_ENTRIES < PHYS_PAGES)
      $fatal(1, "PT_ENTRIES must cover every physical page");
    if (PHYS_PAGES < 2)
      $fatal(1, "Alias page needs at least two physical pages");
  end


  // ================= Member 3: assertions & coverage =================
`ifndef SYNTHESIS
  logic [31:0] prev_hit_q, prev_miss_q, prev_tlb_miss_q, prev_walk_q;
  integer      m_idx;
  int cov_walk_ok, cov_fault_invalid, cov_fault_perm_walk, cov_fault_perm_tlbhit;
  int cov_load_fault, cov_store_fault, cov_alias_access, cov_cache_wait_cycles;

  always_comb m_idx = int'(req_vaddr_q[PAGE_BITS + PT_INDEX_W - 1:PAGE_BITS]);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      prev_hit_q <= 32'd0; prev_miss_q <= 32'd0;
      prev_tlb_miss_q <= 32'd0; prev_walk_q <= 32'd0;
      cov_walk_ok <= 0; cov_fault_invalid <= 0; cov_fault_perm_walk <= 0;
      cov_fault_perm_tlbhit <= 0; cov_load_fault <= 0; cov_store_fault <= 0;
      cov_alias_access <= 0; cov_cache_wait_cycles <= 0;
    end else begin
      prev_hit_q <= cache_hit_count;   prev_miss_q <= cache_miss_count;
      prev_tlb_miss_q <= tlb_miss_count; prev_walk_q <= page_walk_count;

      // M1: only a translated, in-range physical address reaches the cache.
      assert (state_q != M_CACHE || translated_addr_q < 32'(DMEM_BYTES))
        else $error("M1: cache request with out-of-range physical address 0x%08h", translated_addr_q);
      // M2: every TLB miss causes exactly one page walk (walk is 1 cycle behind).
      assert ((tlb_miss_count - page_walk_count) == ((state_q == M_WALK) ? 32'd1 : 32'd0))
        else $error("M2: TLB-miss / page-walk accounting broken (miss=%0d walk=%0d)",
                    tlb_miss_count, page_walk_count);
      // M3: the TLB is refilled only while walking and only with a permitted PTE.
      assert (!tlb_refill_en || (state_q == M_WALK && pte_match && pte_permission_ok))
        else $error("M3: illegal TLB refill");
      // M4: a store can never reach the cache through a read-only PTE.
      assert (!(state_q == M_CACHE && req_write_q) || pte_write[m_idx])
        else $error("M4: store to read-only page reached the cache");
      // M5: a faulting access never issues a cache request, and ready/fault are exclusive.
      assert (!(mem_fault_valid && cache_req_valid))
        else $error("M5: cache request during fault");
      assert (!(mem_fault_valid && mem_ready))
        else $error("M5: ready and fault asserted together");
      // M6: backing memory is written only on behalf of a valid in-flight store.
      assert (!(backing_req_valid && backing_req_we) || (valid && ctrl.mem_write))
        else $error("M6: backing-memory write without a valid store in MEM");
      // M7: a fault is raised only for an invalid mapping or a permission violation.
      assert (state_q != M_FAULT ||
              !(pte_valid[m_idx] && pte_vpn[m_idx] == req_vaddr_q[31:PAGE_BITS] &&
                (req_write_q ? pte_write[m_idx] : pte_read[m_idx])) )
        else $error("M7: fault raised for a legal mapping");
      // M8: translated address keeps the page offset.
      assert (state_q != M_CACHE ||
              translated_addr_q[PAGE_BITS-1:0] == req_vaddr_q[PAGE_BITS-1:0])
        else $error("M8: page offset changed by translation");

      // ---- coverage ----
      if (state_q == M_WALK && pte_match && pte_permission_ok) cov_walk_ok <= cov_walk_ok + 1;
      if (state_q == M_WALK && !pte_match) cov_fault_invalid <= cov_fault_invalid + 1;
      if (state_q == M_WALK && pte_match && !pte_permission_ok)
        cov_fault_perm_walk <= cov_fault_perm_walk + 1;
      if (state_q == M_IDLE && mem_operation && tlb_hit && tlb_perm_fault)
        cov_fault_perm_tlbhit <= cov_fault_perm_tlbhit + 1;
      if (state_q == M_FAULT && req_write_q)  cov_store_fault <= cov_store_fault + 1;
      if (state_q == M_FAULT && !req_write_q) cov_load_fault  <= cov_load_fault + 1;
      if (state_q == M_CACHE && req_vaddr_q[31:PAGE_BITS] == VPN_W'(PHYS_PAGES))
        cov_alias_access <= cov_alias_access + 1;
      if (state_q == M_CACHE && !cache_resp_ready) cov_cache_wait_cycles <= cov_cache_wait_cycles + 1;
    end
  end

  final begin
    $display("COVERAGE_MMU walk_ok=%0d fault_invalid=%0d fault_perm_walk=%0d fault_perm_tlbhit=%0d load_faults=%0d store_faults=%0d alias_cache_reqs=%0d cache_wait_cycles=%0d",
             cov_walk_ok, cov_fault_invalid, cov_fault_perm_walk, cov_fault_perm_tlbhit,
             cov_load_fault, cov_store_fault, cov_alias_access, cov_cache_wait_cycles);
  end
`endif
`endif // NO_MEMHIER

endmodule : mem_stage
