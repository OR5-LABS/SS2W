// formal/ss2w_formal.sv — Formal SVA verification harness for SS2W 2-way superscalar core
`timescale 1ns/1ps
`default_nettype none

module ss2w_formal (
  input wire clk,
  input wire rst
);
  import three_sipp_esr_pkg::*;

  logic [31:0] imem_addr, imem_rdata, imem_rdata2;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic        dmem_re, dmem_we;
  logic [3:0]  dmem_be;

  logic        retA_valid;
  logic [31:0] retA_pc, retA_instr, retA_val;
  logic        retA_rd_we;
  logic [4:0]  retA_rd;

  logic        retB_valid;
  logic [31:0] retB_pc, retB_instr, retB_val;
  logic        retB_rd_we;
  logic [4:0]  retB_rd;

  ss2w_core #(
    .RESET_PC(32'h0000_0000)
  ) dut (
    .clk          (clk),
    .rst          (rst),
    .imem_addr    (imem_addr),
    .imem_rdata   (imem_rdata),
    .imem_rdata2  (imem_rdata2),
    .dmem_addr    (dmem_addr),
    .dmem_re      (dmem_re),
    .dmem_we      (dmem_we),
    .dmem_be      (dmem_be),
    .dmem_wdata   (dmem_wdata),
    .dmem_rdata   (dmem_rdata),
    .retA_valid   (retA_valid),
    .retA_pc      (retA_pc),
    .retA_instr   (retA_instr),
    .retA_rd_we   (retA_rd_we),
    .retA_rd      (retA_rd),
    .retA_val     (retA_val),
    .retB_valid   (retB_valid),
    .retB_pc      (retB_pc),
    .retB_instr   (retB_instr),
    .retB_rd_we   (retB_rd_we),
    .retB_rd      (retB_rd),
    .retB_val     (retB_val)
  );

  always @(posedge clk) begin
    if (!rst) begin
      // PC word aligned
      assert (imem_addr[1:0] == 2'b00);
      // Lane A rd=0 invariant
      if (retA_valid && retA_rd_we && (retA_rd == 5'd0)) begin
        assert (retA_val == 32'd0);
      end
      // Lane B rd=0 invariant
      if (retB_valid && retB_rd_we && (retB_rd == 5'd0)) begin
        assert (retB_val == 32'd0);
      end
    end
  end

endmodule
`default_nettype wire
