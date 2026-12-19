// ============================================================
// tb_core.sv — Verilator 5+ self-checking testbench harness.
//
// Loads a .hex program into instruction memory, dumps waveforms
// to dump.vcd, writes retirement traces to retire_log.txt, and
// halts cleanly when EBREAK retires (or after MAX_CYCLES).
//
// Log format (matches sw/golden_model.py):
//   <pc_hex> R <rd_dec> <wdata_hex>          (reg writes, rd != 0)
//   <pc_hex> M <addr_hex> <data_hex> <size>  (stores)
// ============================================================
`timescale 1ns/1ps

module tb_core;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  logic [31:0] trap_vector = 32'h0000_0100;

  core_top dut (
      .clk        (clk),
      .rst_n      (rst_n),
      .trap_vector(trap_vector)
  );

  always #5 clk <= ~clk;

  integer trace_fd;
  integer trap_fd;
  string  program_hex;
  int     max_cycles;
  int     cycle_count = 0;

  initial begin
    if (!$value$plusargs("PROGRAM=%s", program_hex))
      program_hex = "tb/programs/sample_hazards.hex";
    if (!$value$plusargs("MAX_CYCLES=%d", max_cycles))
      max_cycles = 1000;
    if (!$value$plusargs("TRAP_VECTOR=%h", trap_vector))
      trap_vector = 32'h0000_0100;

    $dumpfile("dump.vcd");
    $dumpvars(0, tb_core);

    $readmemh(program_hex, dut.if_stage_inst.imem_inst.mem);

    trace_fd = $fopen("retire_log.txt", "w");
    if (trace_fd == 0) begin
      $fatal(1, "ERROR: could not open retire_log.txt for writing");
    end

    trap_fd = $fopen("trap_log.txt", "w");
    if (trap_fd == 0) begin
      $fatal(1, "ERROR: could not open trap_log.txt for writing");
    end

    rst_n = 1'b0;
    repeat (2) @(posedge clk);
    rst_n = 1'b1;

    while (cycle_count < max_cycles) begin
      @(posedge clk);
      cycle_count++;
    end

    $fclose(trace_fd);
    $fclose(trap_fd);
    $display("tb_core: reached MAX_CYCLES (%0d) on %s", max_cycles, program_hex);
    $finish;
  end

  logic [31:0] retire_pc;
  assign retire_pc = dut.memwb_pc4_q - 32'd4;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      // Held in reset: no trace logging
    end else begin
      // Trap log: "<faulting pc> <cause>", compared with the golden model.
      if (dut.trap_taken && !(dut.memwb_valid_q && dut.memwb_ctrl_q.is_ebreak))
        $fdisplay(trap_fd, "%08h %0d", dut.trap_report_pc, dut.trap_report_cause);
      if (dut.memwb_valid_q) begin
      if (dut.memwb_ctrl_q.is_ebreak) begin
        $fclose(trace_fd);
        $fclose(trap_fd);
        $display("tb_core: EBREAK retired at PC=0x%08h after %0d cycles (%s)",
                 retire_pc, cycle_count, program_hex);
        $finish;
      end else if (dut.memwb_ctrl_q.reg_write && (dut.memwb_rd_addr_q != 5'd0)) begin
        $fdisplay(trace_fd, "%08h R %0d %08h",
                  retire_pc, dut.memwb_rd_addr_q, dut.memwb_wb_data_q);
      end else if (dut.memwb_ctrl_q.mem_write) begin
        $fdisplay(trace_fd, "%08h M %08h %08h %0d",
                  retire_pc, dut.memwb_store_addr_q, dut.memwb_store_data_q,
                  dut.memwb_ctrl_q.mem_size);
      end
      end
    end
  end

endmodule : tb_core
