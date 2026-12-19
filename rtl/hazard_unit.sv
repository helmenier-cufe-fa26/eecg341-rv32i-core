module hazard_unit import rv32i_pkg::*; (
    input  logic [4:0] id_rs1_addr,
    input  logic [4:0] id_rs2_addr,

    input  logic [4:0] idex_rs1_addr,
    input  logic [4:0] idex_rs2_addr,
    input  logic [4:0] idex_rd_addr,
    input  logic       idex_mem_read,

    input  logic [4:0] exmem_rd_addr,
    input  logic       exmem_reg_write,

    input  logic [4:0] memwb_rd_addr,
    input  logic       memwb_reg_write,

    output logic [1:0] fwd_a_sel,
    output logic [1:0] fwd_b_sel,
    output logic       stall_if,
    output logic       stall_id,
    output logic       bubble_ex
);

  // Forwarding A: EX/MEM (01) has priority over MEM/WB (10)
  always_comb begin
    if (exmem_reg_write && (exmem_rd_addr != 5'd0) && (exmem_rd_addr == idex_rs1_addr))
      fwd_a_sel = 2'b01;
    else if (memwb_reg_write && (memwb_rd_addr != 5'd0) && (memwb_rd_addr == idex_rs1_addr))
      fwd_a_sel = 2'b10;
    else
      fwd_a_sel = 2'b00;
  end

  // Forwarding B
  always_comb begin
    if (exmem_reg_write && (exmem_rd_addr != 5'd0) && (exmem_rd_addr == idex_rs2_addr))
      fwd_b_sel = 2'b01;
    else if (memwb_reg_write && (memwb_rd_addr != 5'd0) && (memwb_rd_addr == idex_rs2_addr))
      fwd_b_sel = 2'b10;
    else
      fwd_b_sel = 2'b00;
  end

  // Load-use hazard
  logic load_use;
  assign load_use = idex_mem_read && (idex_rd_addr != 5'd0) &&
                    ((idex_rd_addr == id_rs1_addr) || (idex_rd_addr == id_rs2_addr));

  assign stall_if  = load_use;
  assign stall_id  = load_use;
  assign bubble_ex = load_use;

endmodule : hazard_unit
