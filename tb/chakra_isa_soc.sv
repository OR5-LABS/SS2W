// ============================================================================
// chakra_isa_soc.sv — test-only SoC for the OFFICIAL riscv-tests (run_isa.sh).
//
// The official tests link code and data together into one read/write memory
// (see third_party/compliance/env_p/link.ld), which the product SoC
// (rtl/chakra_soc.sv) does not provide: there instructions live in a separate
// read-only IMEM. So this harness wraps the unmodified chakra_core in a single
// unified RAM at 0x8000_0000 (= the reset PC) plus the memory-mapped tohost
// register at 0x2000_0000 that the environment writes its verdict to.
//
// Chakra fetches an aligned instruction pair every cycle, so the fetch port
// returns word@pc and word@pc+4 from the same RAM.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module chakra_isa_soc
  import three_sipp_esr_pkg::*;
#(
  parameter int unsigned RAM_WORDS = 16384,                  // 64 KB
  parameter logic [XLEN-1:0] BASE   = 32'h8000_0000,
  parameter logic [XLEN-1:0] TOHOST = 32'h2000_0000
)(
  input  logic clk, rst,
  output logic [XLEN-1:0] tohost, output logic tohost_we,
  output logic retA_valid, output logic [XLEN-1:0] retA_pc, retA_instr,
  output logic retB_valid, output logic [XLEN-1:0] retB_pc, retB_instr
);
  localparam int AW = $clog2(RAM_WORDS);
  logic [XLEN-1:0] ram [0:RAM_WORDS-1];

  logic [XLEN-1:0] iaddr, irdata, irdata2, daddr, dwdata, drdata;
  logic dre, dwe; logic [3:0] dbe;

  chakra_core #(.RESET_PC(BASE)) u_core (
    .clk(clk), .rst(rst),
    .imem_addr(iaddr), .imem_rdata(irdata), .imem_rdata2(irdata2),
    .dmem_addr(daddr), .dmem_re(dre), .dmem_we(dwe), .dmem_be(dbe),
    .dmem_wdata(dwdata), .dmem_rdata(drdata),
    .retA_valid(retA_valid), .retA_pc(retA_pc), .retA_instr(retA_instr),
    .retA_rd_we(), .retA_rd(), .retA_val(),
    .retB_valid(retB_valid), .retB_pc(retB_pc), .retB_instr(retB_instr),
    .retB_rd_we(), .retB_rd(), .retB_val());

  // BASE is 64 KB-aligned, so the low bits index the RAM directly.
  wire [AW-1:0] iidx = iaddr[AW+1:2];
  wire [AW-1:0] didx = daddr[AW+1:2];
  assign irdata  = ram[iidx];
  assign irdata2 = ram[iidx + 1'b1];              // word @ pc+4 (fetch pair)

  wire in_ram = (daddr[XLEN-1:16] == BASE[XLEN-1:16]);
  assign drdata = in_ram ? ram[didx] : 32'h0;

  logic twe; logic [XLEN-1:0] tr; assign tohost = tr; assign tohost_we = twe;

  wire [XLEN-1:0] cur = ram[didx];
  wire [XLEN-1:0] merged = {dbe[3]?dwdata[31:24]:cur[31:24], dbe[2]?dwdata[23:16]:cur[23:16],
                            dbe[1]?dwdata[15:8] :cur[15:8],  dbe[0]?dwdata[7:0] :cur[7:0]};
  always_ff @(posedge clk) begin
    twe <= 1'b0;
    if (dwe) begin
      if (in_ram) ram[didx] <= merged;
      else if (daddr == TOHOST) begin tr <= dwdata; twe <= 1'b1; end
    end
  end
endmodule
