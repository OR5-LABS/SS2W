// ============================================================================
// chakra_soc.sv — SoC for the dual-issue Chakra core. Provides a 2-word
// instruction fetch (word@pc and word@pc+4) and a single data port.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module chakra_soc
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
  logic [XLEN-1:0] imem [0:IMEM_WORDS-1];
  logic [XLEN-1:0] dram [0:DRAM_WORDS-1];

  logic [XLEN-1:0] iaddr, irdata, irdata2, daddr, dwdata, drdata;
  logic dre,dwe; logic [3:0] dbe;

  chakra_core u_core(.clk(clk),.rst(rst),
    .imem_addr(iaddr),.imem_rdata(irdata),.imem_rdata2(irdata2),
    .dmem_addr(daddr),.dmem_re(dre),.dmem_we(dwe),.dmem_be(dbe),.dmem_wdata(dwdata),.dmem_rdata(drdata),
    .retA_valid(retA_valid),.retA_pc(retA_pc),.retA_instr(retA_instr),
    .retA_rd_we(retA_rd_we),.retA_rd(retA_rd),.retA_val(retA_val),
    .retB_valid(retB_valid),.retB_pc(retB_pc),.retB_instr(retB_instr),
    .retB_rd_we(retB_rd_we),.retB_rd(retB_rd),.retB_val(retB_val));

  wire [$clog2(IMEM_WORDS)-1:0] idx = iaddr[$clog2(IMEM_WORDS)+1:2];
  assign irdata  = imem[idx];
  assign irdata2 = imem[idx + 1'b1];

  wire in_dram=(daddr>=DRAM_BASE)&&(daddr<DRAM_BASE+DRAM_WORDS*4);
  wire [$clog2(DRAM_WORDS)-1:0] dramidx=daddr[$clog2(DRAM_WORDS)+1:2]-DRAM_BASE[$clog2(DRAM_WORDS)+1:2];
  wire in_imem=(daddr<IMEM_WORDS*4);
  wire [$clog2(IMEM_WORDS)-1:0] didx=daddr[$clog2(IMEM_WORDS)+1:2];
  assign drdata=in_dram?dram[dramidx]:in_imem?imem[didx]:32'h0;

  logic twe; logic [XLEN-1:0] tr; assign tohost=tr; assign tohost_we=twe;
  wire [XLEN-1:0] cur=dram[dramidx];
  wire [XLEN-1:0] merged={dbe[3]?dwdata[31:24]:cur[31:24],dbe[2]?dwdata[23:16]:cur[23:16],
                          dbe[1]?dwdata[15:8]:cur[15:8],dbe[0]?dwdata[7:0]:cur[7:0]};
  always_ff @(posedge clk) begin
    twe<=1'b0;
    if(dwe) begin
      if(in_dram) dram[dramidx]<=merged;
      else if(daddr==TOHOST_ADDR) begin tr<=dwdata; twe<=1'b1; end
    end
  end
endmodule
