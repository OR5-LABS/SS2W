// ============================================================================
// tb_chakra_isa.sv — testbench for the official riscv-tests (see run_isa.sh).
// Loads a test image into the unified RAM of chakra_isa_soc, runs it, and
// prints exactly one verdict line:
//   ISA: PASS                     tohost == 1
//   ISA: FAIL (test N)            tohost == (TESTNUM<<1)|1 from RVTEST_FAIL
//   ISA: FAIL (trap, tohost=0x..) an unexpected trap (TESTNUM|1337)
//   ISA: TIMEOUT                  no tohost write within the cycle budget
// +TRACE=1 prints each retired instruction (both lanes, program order).
// ============================================================================
`timescale 1ns/1ps
module tb_chakra_isa;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;
  logic [31:0] tohost; logic tohost_we;
  logic rAv, rBv; logic [31:0] rApc, rAin, rBpc, rBin;

  chakra_isa_soc dut (.clk(clk), .rst(rst), .tohost(tohost), .tohost_we(tohost_we),
    .retA_valid(rAv), .retA_pc(rApc), .retA_instr(rAin),
    .retB_valid(rBv), .retB_pc(rBpc), .retB_instr(rBin));

  string hexf; integer i, cyc = 0, limit = 200000, trace = 0, n_ret = 0, n_dual = 0;
  initial begin
    if (!$value$plusargs("HEX=%s", hexf)) begin $display("ISA: FATAL no +HEX"); $finish; end
    if ($value$plusargs("TRACE=%d", trace)) ;
    if ($value$plusargs("LIMIT=%d", limit)) ;
    for (i = 0; i < 16384; i = i + 1) dut.ram[i] = 32'h0;
    $readmemh(hexf, dut.ram);
    rst = 1; repeat (4) @(posedge clk); rst = 0;
  end

  always @(posedge clk) if (!rst) begin
    if (rAv) begin n_ret++; if (trace) $display("[T] cyc=%0d pc=%08x instr=%08x", cyc, rApc, rAin); end
    if (rBv) begin n_ret++; n_dual++; if (trace) $display("[T] cyc=%0d pc=%08x instr=%08x", cyc, rBpc, rBin); end
  end

  always @(posedge clk) begin
    if (!rst) cyc <= cyc + 1;
    if (tohost_we) begin
      $display("[ISA] tohost=0x%08x cycles=%0d retired=%0d dual-issued=%0d",
               tohost, cyc, n_ret, n_dual);
      if (tohost == 32'd1)              $display("ISA: PASS");
      else if (tohost[31:16] != 16'd0 || tohost >= 32'd1337)
                                        $display("ISA: FAIL (trap, tohost=0x%08x)", tohost);
      else                              $display("ISA: FAIL (test %0d)", tohost >> 1);
      $finish;
    end
    if (cyc > limit) begin $display("ISA: TIMEOUT after %0d cycles", cyc); $finish; end
  end
endmodule
