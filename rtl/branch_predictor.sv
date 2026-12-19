// ============================================================
// branch_predictor.sv — 2-bit saturating BHT + direct-mapped BTB
// Index = PC[IDX_W+1:2]. BTB stores tag + target + valid.
// STATIC=1 forces always-not-taken (for CPI comparison).
// ============================================================
module branch_predictor #(
    parameter int ENTRIES = 64,
    parameter bit STATIC  = 1'b0
) (
    input  logic        clk,
    input  logic        rst_n,

    // Fetch-stage prediction query
    input  logic [31:0] fetch_pc,
    output logic        pred_taken,
    output logic [31:0] pred_target,

    // Execute-stage resolution update
    input  logic        update_en,
    input  logic [31:0] update_pc,
    input  logic        update_taken,
    input  logic [31:0] update_target
);

  localparam int IDX_W = $clog2(ENTRIES);
  localparam int TAG_W = 32 - IDX_W - 2;

  logic [1:0]         bht [ENTRIES];
  logic               btb_valid  [ENTRIES];
  logic [TAG_W-1:0]   btb_tag    [ENTRIES];
  logic [31:0]        btb_target [ENTRIES];

  logic [IDX_W-1:0] f_idx, u_idx;
  logic [TAG_W-1:0] f_tag, u_tag;

  assign f_idx = fetch_pc[IDX_W+1:2];
  assign f_tag = fetch_pc[31:IDX_W+2];
  assign u_idx = update_pc[IDX_W+1:2];
  assign u_tag = update_pc[31:IDX_W+2];

  logic btb_hit;
  assign btb_hit = btb_valid[f_idx] && (btb_tag[f_idx] == f_tag);

  // Predict taken only on BTB hit and BHT says taken (MSB set)
  assign pred_taken  = !STATIC && btb_hit && bht[f_idx][1];
  assign pred_target = pred_taken ? btb_target[f_idx] : (fetch_pc + 32'd4);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (int i = 0; i < ENTRIES; i++) begin
        bht[i]        <= 2'b01;   // weakly not-taken
        btb_valid[i]  <= 1'b0;
        btb_tag[i]    <= '0;
        btb_target[i] <= 32'd0;
      end
    end else if (update_en) begin
      // 2-bit saturating counter
      if (update_taken) begin
        if (bht[u_idx] != 2'b11) bht[u_idx] <= bht[u_idx] + 2'd1;
      end else begin
        if (bht[u_idx] != 2'b00) bht[u_idx] <= bht[u_idx] - 2'd1;
      end
      // Allocate/refresh BTB entry on taken branches
      if (update_taken) begin
        btb_valid[u_idx]  <= 1'b1;
        btb_tag[u_idx]    <= u_tag;
        btb_target[u_idx] <= update_target;
      end
    end
  end

endmodule : branch_predictor
