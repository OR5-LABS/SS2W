// ============================================================================
// tb_chakra.sv — Self-checking TB for the dual-issue Chakra superscalar.
// Prints lane-A then lane-B retires (program order) under +TRACE for cosim.
// Also reports dual-issue rate. tohost: 1=PASS, else FAIL.
// ============================================================================
`timescale 1ns/1ps
module tb_chakra;
  logic clk=0; always #5 clk=~clk;
  logic rst;
  logic [31:0] tohost; logic tohost_we;
  logic rAv,rArw,rBv,rBrw; logic [4:0] rArd,rBrd;
  logic [31:0] rApc,rAin,rAval,rBpc,rBin,rBval;

  chakra_soc dut(.clk(clk),.rst(rst),.tohost(tohost),.tohost_we(tohost_we),
    .retA_valid(rAv),.retA_pc(rApc),.retA_instr(rAin),.retA_rd_we(rArw),.retA_rd(rArd),.retA_val(rAval),
    .retB_valid(rBv),.retB_pc(rBpc),.retB_instr(rBin),.retB_rd_we(rBrw),.retB_rd(rBrd),.retB_val(rBval));

  string imem_file; integer i,cycle=0,trace=0,n_ret=0,n_dual=0,maxcyc=20000000;
  initial begin
    if(!$value$plusargs("IMEM=%s",imem_file)) begin $display("FATAL no +IMEM"); $finish; end
    if($value$plusargs("TRACE=%d",trace)) ;
    if($value$plusargs("MAXCYC=%d",maxcyc)) ;
    for(i=0;i<8192;i=i+1) begin dut.imem[i]=32'h13; dut.dram[i]=0; end
    $display("[TB] Loading IMEM: %s",imem_file); $readmemh(imem_file,dut.imem);
    rst=1; repeat(4) @(posedge clk); rst=0; $display("[TB] Reset released");
  end

  always @(posedge clk) if(!rst) begin
    dut.dram[8191] <= cycle;
    if(dut.dwe && dut.daddr == 32'h1000_0000) begin
      $write("%c", dut.dwdata[7:0]);
      $fflush();
    end
    if(rAv) begin n_ret++; if(trace) $display("RETIRE pc=%08x instr=%08x rdwe=%0d rd=%0d rdval=%08x",rApc,rAin,rArw,rArd,rAval); end
    if(rBv) begin n_ret++; n_dual++; if(trace) $display("RETIRE pc=%08x instr=%08x rdwe=%0d rd=%0d rdval=%08x",rBpc,rBin,rBrw,rBrd,rBval); end
  end

  always @(posedge clk) begin
    if(!rst) cycle<=cycle+1;
    if(tohost_we) begin
      $display("[TB] tohost write: 0x%08x at cycle %0d",tohost,cycle);
      $display("[TB] retired=%0d  dual-issued pairs=%0d",n_ret,n_dual);
      if(tohost==32'd1) $display("[TB] PASS"); else $display("[TB] FAIL (code %0d)",tohost);
      $finish;
    end
    if(cycle>maxcyc) begin $display("[TB] TIMEOUT"); $finish; end   // configurable timeout
  end
endmodule
