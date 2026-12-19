// ============================================================
// cache.sv — Blocking, write-through, write-allocate data cache.
// Supports direct-mapped (ASSOC=1) or 2-way set-associative mode.
// A miss fills every 32-bit word in the selected cache line.
// ============================================================
module cache #(
    parameter int NUM_SETS   = 16,
    parameter int BLOCK_SIZE = 16, // bytes per cache line
    parameter int ASSOC      = 1   // 1 = direct-mapped, 2 = 2-way
) (
    input  logic        clk,
    input  logic        rst_n,

    // CPU-side request. Keep req_valid and all request fields stable
    // until resp_ready is asserted.
    input  logic        req_valid,
    input  logic        req_we,
    input  logic [31:0] req_addr,
    input  logic [31:0] req_wdata,
    input  logic [1:0]  req_size,
    input  logic        req_unsigned,
    output logic [31:0] resp_rdata,
    output logic        resp_ready,

    // Backing memory interface. One 32-bit beat is transferred per
    // cycle while mem_req_valid && mem_resp_ready.
    output logic        mem_req_valid,
    output logic        mem_req_we,
    output logic [31:0] mem_req_addr,
    output logic [31:0] mem_req_wdata,
    output logic [1:0]  mem_req_size,
    input  logic [31:0] mem_resp_rdata,
    input  logic        mem_resp_ready,

    output logic [31:0] hit_count,
    output logic [31:0] miss_count
);

  localparam int OFFSET_BITS   = $clog2(BLOCK_SIZE);
  localparam int SET_BITS      = $clog2(NUM_SETS);
  localparam int TAG_BITS      = 32 - OFFSET_BITS - SET_BITS;
  localparam int WORDS_PER_LINE = BLOCK_SIZE / 4;

  typedef enum logic [2:0] {C_IDLE, C_FILL, C_WRITE_THROUGH, C_RESP} cache_state_e;
  cache_state_e state_q;

  logic                    valid_array [0:NUM_SETS-1][0:ASSOC-1];
  logic [TAG_BITS-1:0]      tag_array   [0:NUM_SETS-1][0:ASSOC-1];
  logic [31:0]              data_array  [0:NUM_SETS-1][0:ASSOC-1][0:WORDS_PER_LINE-1];
  integer                   replacement_way [0:NUM_SETS-1];

  logic [31:0] req_addr_q;
  logic [31:0] req_wdata_q;
  logic [1:0]  req_size_q;
  logic        req_we_q;
  logic [SET_BITS-1:0] req_set_q;
  logic [TAG_BITS-1:0] req_tag_q;
  logic [31:0] line_base_q;
  integer req_way_q;
  integer fill_word_q;
  logic req_unsigned_q;

  logic [SET_BITS-1:0] req_set_comb;
  logic [TAG_BITS-1:0] req_tag_comb;
  integer req_word_comb;
  integer hit_way_comb;
  integer victim_way_comb;
  logic hit_comb;

  function automatic logic [31:0] merge_store_word(
      input logic [31:0] old_word,
      input logic [31:0] new_data,
      input logic [1:0]  size,
      input logic [1:0]  byte_offset
  );
    logic [31:0] result;
    begin
      result = old_word;
      unique case (size)
        2'b00: begin
          unique case (byte_offset)
            2'd0: result[7:0]   = new_data[7:0];
            2'd1: result[15:8]  = new_data[7:0];
            2'd2: result[23:16] = new_data[7:0];
            default: result[31:24] = new_data[7:0];
          endcase
        end
        2'b01: begin
          if (byte_offset[1]) result[31:16] = new_data[15:0];
          else                result[15:0]  = new_data[15:0];
        end
        default: result = new_data;
      endcase
      merge_store_word = result;
    end
  endfunction

  function automatic logic [31:0] extract_load_data(
      input logic [31:0] word,
      input logic [1:0]  size,
      input logic        is_unsigned,
      input logic [1:0]  byte_offset
  );
    logic [31:0] shifted;
    begin
      shifted = word >> (8 * byte_offset);
      unique case (size)
        2'b00: extract_load_data = is_unsigned ? {24'd0, shifted[7:0]}
                                                : {{24{shifted[7]}}, shifted[7:0]};
        2'b01: extract_load_data = is_unsigned ? {16'd0, shifted[15:0]}
                                                : {{16{shifted[15]}}, shifted[15:0]};
        default: extract_load_data = word;
      endcase
    end
  endfunction

  // The current ISA subset supports LB/LBU/LH/LHU/LW and SB/SH/SW.

  always_comb begin
    req_set_comb  = req_addr[OFFSET_BITS + SET_BITS - 1:OFFSET_BITS];
    req_tag_comb  = req_addr[31:OFFSET_BITS + SET_BITS];
    req_word_comb = int'((req_addr >> 2) & (WORDS_PER_LINE-1));

    hit_comb      = 1'b0;
    hit_way_comb  = -1;
    for (int w = 0; w < ASSOC; w++) begin
      if (valid_array[req_set_comb][w] &&
          tag_array[req_set_comb][w] == req_tag_comb) begin
        hit_comb     = 1'b1;
        hit_way_comb = w;
      end
    end

    victim_way_comb = replacement_way[req_set_comb];
    for (int w = ASSOC-1; w >= 0; w--) begin
      if (!valid_array[req_set_comb][w]) victim_way_comb = w;
    end
  end

  always_comb begin
    mem_req_valid = 1'b0;
    mem_req_we    = 1'b0;
    mem_req_addr  = 32'd0;
    mem_req_wdata = 32'd0;
    mem_req_size  = 2'b10;

    if (state_q == C_FILL) begin
      mem_req_valid = 1'b1;
      mem_req_we    = 1'b0;
      mem_req_addr  = line_base_q + (fill_word_q * 4);
      mem_req_size  = 2'b10;
    end else if (state_q == C_WRITE_THROUGH) begin
      mem_req_valid = 1'b1;
      mem_req_we    = 1'b1;
      mem_req_addr  = req_addr_q;
      mem_req_wdata = req_wdata_q;
      mem_req_size  = req_size_q;
    end else if ((state_q == C_IDLE) && req_valid && hit_comb && req_we) begin
      mem_req_valid = 1'b1;
      mem_req_we    = 1'b1;
      mem_req_addr  = req_addr;
      mem_req_wdata = req_wdata;
      mem_req_size  = req_size;
    end
  end

  always_comb begin
    resp_ready = 1'b0;
    resp_rdata = 32'd0;

    if (state_q == C_RESP) begin
      resp_ready = 1'b1;
      if (!req_we_q) begin
        resp_rdata = extract_load_data(
            data_array[req_set_q][req_way_q][int'((req_addr_q >> 2) & (WORDS_PER_LINE-1))],
            req_size_q, req_unsigned_q, req_addr_q[1:0]);
      end
    end else if ((state_q == C_IDLE) && req_valid && hit_comb) begin
      if (!req_we) begin
        resp_rdata = extract_load_data(
            data_array[req_set_comb][hit_way_comb][req_word_comb],
            req_size, req_unsigned, req_addr[1:0]);
      end
      resp_ready = !req_we || mem_resp_ready;
    end
  end


  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q       <= C_IDLE;
      req_addr_q    <= 32'd0;
      req_wdata_q   <= 32'd0;
      req_size_q    <= 2'b10;
      req_we_q      <= 1'b0;
      req_unsigned_q <= 1'b0;
      req_set_q     <= '0;
      req_tag_q     <= '0;
      line_base_q   <= 32'd0;
      req_way_q     <= 0;
      fill_word_q   <= 0;
      hit_count     <= 32'd0;
      miss_count    <= 32'd0;
      for (int s = 0; s < NUM_SETS; s++) begin
        replacement_way[s] <= 0;
        for (int w = 0; w < ASSOC; w++) begin
          valid_array[s][w] <= 1'b0;
          tag_array[s][w]   <= '0;
          for (int b = 0; b < WORDS_PER_LINE; b++)
            data_array[s][w][b] <= 32'd0;
        end
      end
    end else begin
      unique case (state_q)
        C_IDLE: begin
          if (req_valid) begin
            if (hit_comb) begin
              if (!req_we || mem_resp_ready) begin
                hit_count <= hit_count + 32'd1;
                if (ASSOC > 1)
                  replacement_way[req_set_comb] <= (hit_way_comb == 0) ? 1 : 0;
                else
                  replacement_way[req_set_comb] <= 0;
                if (req_we) begin
                  data_array[req_set_comb][hit_way_comb][req_word_comb] <=
                      merge_store_word(data_array[req_set_comb][hit_way_comb][req_word_comb],
                                       req_wdata, req_size, req_addr[1:0]);
                end
              end
            end else begin
              miss_count  <= miss_count + 32'd1;
              req_addr_q  <= req_addr;
              req_wdata_q <= req_wdata;
              req_size_q  <= req_size;
              req_we_q    <= req_we;
              req_unsigned_q <= req_unsigned;
              req_set_q   <= req_set_comb;
              req_tag_q   <= req_tag_comb;
              req_way_q   <= victim_way_comb;
              line_base_q <= {req_addr[31:OFFSET_BITS], {OFFSET_BITS{1'b0}}};
              fill_word_q <= 0;
              state_q     <= C_FILL;
            end
          end
        end

        C_FILL: begin
          if (mem_req_valid && mem_resp_ready) begin
            data_array[req_set_q][req_way_q][fill_word_q] <= mem_resp_rdata;
            if (fill_word_q == WORDS_PER_LINE-1) begin
              valid_array[req_set_q][req_way_q] <= 1'b1;
              tag_array[req_set_q][req_way_q]   <= req_tag_q;
              if (ASSOC > 1) replacement_way[req_set_q] <= (req_way_q == 0) ? 1 : 0;
              if (req_we_q) state_q <= C_WRITE_THROUGH;
              else          state_q <= C_RESP;
            end else begin
              fill_word_q <= fill_word_q + 1;
            end
          end
        end

        C_WRITE_THROUGH: begin
          if (mem_req_valid && mem_resp_ready) begin
            data_array[req_set_q][req_way_q][int'((req_addr_q >> 2) & (WORDS_PER_LINE-1))] <=
                merge_store_word(
                    data_array[req_set_q][req_way_q][int'((req_addr_q >> 2) & (WORDS_PER_LINE-1))],
                    req_wdata_q, req_size_q, req_addr_q[1:0]);
            state_q <= C_RESP;
          end
        end

        C_RESP: state_q <= C_IDLE;
        default: state_q <= C_IDLE;
      endcase
    end
  end

  // ================= Member 3: assertions & coverage =================
`ifndef SYNTHESIS
  logic [31:0] prev_hit_q, prev_miss_q;
  int cov_read_hit, cov_write_hit, cov_read_miss, cov_write_miss;
  int cov_replacement, cov_fill_lines, cov_way1_hit;
  logic same_tag_dup;

  always_comb begin
    same_tag_dup = 1'b0;
    for (int s = 0; s < NUM_SETS; s++)
      for (int a = 0; a < ASSOC; a++)
        for (int b = a + 1; b < ASSOC; b++)
          if (valid_array[s][a] && valid_array[s][b] && tag_array[s][a] == tag_array[s][b])
            same_tag_dup = 1'b1;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      prev_hit_q <= 32'd0; prev_miss_q <= 32'd0;
      cov_read_hit <= 0; cov_write_hit <= 0; cov_read_miss <= 0; cov_write_miss <= 0;
      cov_replacement <= 0; cov_fill_lines <= 0; cov_way1_hit <= 0;
    end else begin
      prev_hit_q <= hit_count; prev_miss_q <= miss_count;

      // C1: each request is counted exactly once, either as a hit or as a miss.
      assert ((hit_count - prev_hit_q) + (miss_count - prev_miss_q) <= 32'd1)
        else $error("C1: more than one hit/miss counted in a cycle");
      // C2: the response handshake only occurs for a live request.
      assert (!resp_ready || req_valid)
        else $error("C2: resp_ready without req_valid");
      // C3: the cache never answers a request in the same cycle it detects a miss.
      assert (!(state_q == C_IDLE && req_valid && !hit_comb) || !resp_ready)
        else $error("C3: response given on a miss");
      // C4: a fill beat stays inside the selected line and uses read accesses.
      assert (state_q != C_FILL ||
              (fill_word_q < WORDS_PER_LINE && !mem_req_we &&
               mem_req_addr[31:OFFSET_BITS] == line_base_q[31:OFFSET_BITS]))
        else $error("C4: fill beat outside the missing line");
      // C5: write-through - every store drives a backing write; loads never do.
      assert (!(mem_req_valid && mem_req_we) || req_we || req_we_q)
        else $error("C5: backing write issued for a load");
      assert (!(state_q == C_WRITE_THROUGH) || (mem_req_valid && mem_req_we))
        else $error("C5: write-through state without backing write");
      // C6: no duplicate tags in a set, and the hit way is valid and in range.
      assert (!same_tag_dup)
        else $error("C6: duplicate tag in a set");
      assert (!(state_q == C_IDLE && req_valid && hit_comb) ||
              (hit_way_comb >= 0 && hit_way_comb < ASSOC))
        else $error("C6: hit way out of range");

      // ---- coverage ----
      if (state_q == C_IDLE && req_valid && hit_comb && (!req_we || mem_resp_ready)) begin
        if (req_we) cov_write_hit <= cov_write_hit + 1; else cov_read_hit <= cov_read_hit + 1;
        if (hit_way_comb == 1) cov_way1_hit <= cov_way1_hit + 1;
      end
      if (state_q == C_IDLE && req_valid && !hit_comb) begin
        if (req_we) cov_write_miss <= cov_write_miss + 1; else cov_read_miss <= cov_read_miss + 1;
        // replacement = the victim way currently holds a valid line
        if (valid_array[req_set_comb][victim_way_comb]) cov_replacement <= cov_replacement + 1;
      end
      if (state_q == C_FILL && mem_req_valid && mem_resp_ready &&
          fill_word_q == WORDS_PER_LINE-1) cov_fill_lines <= cov_fill_lines + 1;
    end
  end

  final begin
    $display("COVERAGE_CACHE read_hit=%0d write_hit=%0d read_miss=%0d write_miss=%0d replacements=%0d line_fills=%0d way1_hits=%0d",
             cov_read_hit, cov_write_hit, cov_read_miss, cov_write_miss,
             cov_replacement, cov_fill_lines, cov_way1_hit);
  end
`endif

  initial begin
    if ((NUM_SETS < 2) || ((NUM_SETS & (NUM_SETS-1)) != 0))
      $fatal(1, "NUM_SETS must be a power of two and at least two");
    if ((BLOCK_SIZE < 4) || ((BLOCK_SIZE & (BLOCK_SIZE-1)) != 0) ||
        ((BLOCK_SIZE % 4) != 0))
      $fatal(1, "BLOCK_SIZE must be a power of two >= 4 and divisible by 4");
    if ((ASSOC != 1) && (ASSOC != 2))
      $fatal(1, "ASSOC must be 1 or 2");
    if ((OFFSET_BITS + SET_BITS) >= 32)
      $fatal(1, "Cache geometry leaves no tag bits");
  end

endmodule : cache
