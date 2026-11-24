// ============================================================================
// chakra_regfile.sv — 32x32 register file with 4 read + 2 write ports, for the
// dual-issue superscalar Chakra core. x0 reads as zero. Two simultaneous writes
// to different registers are supported (the core forbids same-rd dual-issue).
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module chakra_regfile
  import three_sipp_esr_pkg::*;
(
  input  logic            clk,
  // lane A reads
  input  logic [4:0]      ra1a, ra2a,
  output logic [XLEN-1:0] rd1a, rd2a,
  // lane B reads
  input  logic [4:0]      ra1b, ra2b,
  output logic [XLEN-1:0] rd1b, rd2b,
  // two write ports
  input  logic            wea, web,
  input  logic [4:0]      waa, wab,
  input  logic [XLEN-1:0] wda, wdb
);
  logic [XLEN-1:0] regs [1:31];
  integer ri;
  initial for (ri = 1; ri < 32; ri = ri + 1) regs[ri] = '0;   // deterministic power-up

  assign rd1a = (ra1a==5'd0) ? '0 : regs[ra1a];
  assign rd2a = (ra2a==5'd0) ? '0 : regs[ra2a];
  assign rd1b = (ra1b==5'd0) ? '0 : regs[ra1b];
  assign rd2b = (ra2b==5'd0) ? '0 : regs[ra2b];

  always_ff @(posedge clk) begin
    if (wea && waa!=5'd0) regs[waa] <= wda;
    if (web && wab!=5'd0) regs[wab] <= wdb;   // waa != wab guaranteed by core
  end
endmodule
