// ============================================================================
// ss2w_soc.sv - simulation SoC for SS2W: clocked memories. The instruction memory returns
// one even and one odd word per cycle; the data port reads and writes one word.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module ss2w_soc
  import three_sipp_esr_pkg::*;
#(
  parameter int unsigned IMEM_WORDS = 8192,
  parameter int unsigned DRAM_WORDS = 8192,
  parameter logic [XLEN-1:0] DRAM_BASE   = 32'h8000_0000,
  parameter logic [XLEN-1:0] TOHOST_ADDR = 32'h2000_0000
)(
  input  logic clk, rst,
  output logic [XLEN-1:0] tohost, output logic tohost_we,
  output logic retA_valid, output logic [XLEN-1:0] retA_pc, retA_instr,
  output logic retA_rd_we, output logic [4:0] retA_rd, output logic [XLEN-1:0] retA_val,
  output logic retB_valid, output logic [XLEN-1:0] retB_pc, retB_instr,
  output logic retB_rd_we, output logic [4:0] retB_rd, output logic [XLEN-1:0] retB_val
);
  localparam int IAW = $clog2(IMEM_WORDS), DAW = $clog2(DRAM_WORDS);
  logic [XLEN-1:0] imem [0:IMEM_WORDS-1];
  logic [XLEN-1:0] dram [0:DRAM_WORDS-1];

  logic [XLEN-1:0] iaddr_e, iaddr_o, irdata_e, irdata_o, daddr, dwdata, drdata;
  logic ien, dre, dwe; logic [3:0] dbe;

  ss2w_core u_core (.clk(clk), .rst(rst),
    .imem_addr_e(iaddr_e), .imem_addr_o(iaddr_o), .imem_rdata_e(irdata_e), .imem_rdata_o(irdata_o),
    .dmem_addr(daddr), .dmem_re(dre), .dmem_we(dwe), .dmem_be(dbe), .dmem_wdata(dwdata), .dmem_rdata(drdata),
    .mem_stall(1'b0), .imem_en(ien), .irq_timer(irq_lines[0]), .irq_soft(irq_lines[1]), .irq_ext(irq_lines[2]),
    .retA_valid(retA_valid), .retA_pc(retA_pc), .retA_instr(retA_instr),
    .retA_rd_we(retA_rd_we), .retA_rd(retA_rd), .retA_val(retA_val),
    .retB_valid(retB_valid), .retB_pc(retB_pc), .retB_instr(retB_instr),
    .retB_rd_we(retB_rd_we), .retB_rd(retB_rd), .retB_val(retB_val));

  wire in_dram = (daddr >= DRAM_BASE) && (daddr < DRAM_BASE + DRAM_WORDS*4);
  wire in_imem = (daddr < IMEM_WORDS*4);
  wire [DAW-1:0] dramidx = daddr[DAW+1:2];
  wire [IAW-1:0] didx    = daddr[IAW+1:2];
  // test device: a write to TOHOST_ADDR + 16 sets the interrupt lines {external, software, timer}
  logic [2:0] irq_lines;
  logic twe; logic [XLEN-1:0] tr; assign tohost = tr; assign tohost_we = twe;
  always_ff @(posedge clk) begin
    if (ien) begin irdata_e <= imem[iaddr_e[IAW+1:2]]; irdata_o <= imem[iaddr_o[IAW+1:2]]; end
    drdata   <= in_dram ? dram[dramidx] : in_imem ? imem[didx] : 32'h0;
    twe <= 1'b0;
    if (rst) irq_lines <= 3'd0;
    else if (dwe && daddr == TOHOST_ADDR + 32'd16) irq_lines <= dwdata[2:0];
    if (dwe && !rst) begin
      if (in_dram) begin
        for (int i = 0; i < 4; i++) if (dbe[i]) dram[dramidx][8*i +: 8] <= dwdata[8*i +: 8];
      end else if (daddr == TOHOST_ADDR) begin tr <= dwdata; twe <= 1'b1; end
    end
  end
endmodule
