// ============================================================================
// tb_ss2w_arch.sv — Architectural compliance testbench for SS2W.
//
//   sim/tb_ss2w_arch +IMEM=<hex> +SIGNATURE=<sig_out> \
//                    +SIG_BEGIN=0x... +SIG_END=0x...
//
// One unified 2 MB RAM at 0x0 (code + data, reset PC = 0) and the tohost
// register at 0x2000_0000. SS2W fetches an aligned instruction pair per cycle,
// so the fetch port returns word@pc and word@pc+4. The signature region is
// dumped, one 32-bit word per line, when the test writes tohost.
// ============================================================================
`timescale 1ns/1ps

module tb_ss2w_arch;
  import three_sipp_esr_pkg::*;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  logic rst;

  localparam int MEM_WORDS = 524288;  // 2 MB
  localparam [31:0] TOHOST = 32'h2000_0000;

  logic [31:0] mem [0:MEM_WORDS-1];

  logic [31:0] imem_addr, imem_rdata, imem_rdata2;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic        dmem_re, dmem_we;
  logic [3:0]  dmem_be;

  localparam int AW = $clog2(MEM_WORDS);
  wire in_mem = (dmem_addr < MEM_WORDS*4);
  wire [AW-1:0] mem_idx    = dmem_addr[AW+1:2];
  wire [AW-1:0] ifetch_idx = imem_addr[AW+1:2];

  assign imem_rdata  = mem[ifetch_idx];
  assign imem_rdata2 = mem[ifetch_idx + 1'b1];
  assign dmem_rdata  = in_mem ? mem[mem_idx] : 32'h0;

  wire [31:0] cur_mem = mem[mem_idx];
  wire [31:0] merged_mem = {
    dmem_be[3] ? dmem_wdata[31:24] : cur_mem[31:24],
    dmem_be[2] ? dmem_wdata[23:16] : cur_mem[23:16],
    dmem_be[1] ? dmem_wdata[15:8]  : cur_mem[15:8],
    dmem_be[0] ? dmem_wdata[7:0]   : cur_mem[7:0]
  };

  logic        tohost_we;
  logic [31:0] tohost_val;

  always_ff @(posedge clk) begin
    tohost_we <= 1'b0;
    if (dmem_we) begin
      if (dmem_addr == TOHOST) begin
        tohost_val <= dmem_wdata;
        tohost_we  <= 1'b1;
      end else if (in_mem) begin
        mem[mem_idx] <= merged_mem;
      end
    end
  end

  ss2w_core #(.RESET_PC(32'h0000_0000)) u_core (
    .clk(clk), .rst(rst),
    .imem_addr(imem_addr), .imem_rdata(imem_rdata), .imem_rdata2(imem_rdata2),
    .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_we(dmem_we),
    .dmem_be(dmem_be), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
    .retA_valid(), .retA_pc(), .retA_instr(), .retA_rd_we(), .retA_rd(), .retA_val(),
    .retB_valid(), .retB_pc(), .retB_instr(), .retB_rd_we(), .retB_rd(), .retB_val()
  );

  string imem_file, sig_file;
  integer sig_begin = 0, sig_end = 0;
  integer sig_fd;
  integer i, cycle = 0;
  integer max_cycles = 1000000;

  initial begin
    if (!$value$plusargs("IMEM=%s", imem_file)) begin
      $display("FATAL: no +IMEM=<file> given");
      $finish;
    end
    if ($value$plusargs("MAXCYCLES=%d", max_cycles)) ;
    for (i = 0; i < MEM_WORDS; i = i + 1) mem[i] = 32'h0000_0000;
    $readmemh(imem_file, mem);

    rst = 1'b1;
    repeat (4) @(posedge clk);
    rst = 1'b0;
  end

  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;

    if (tohost_we) begin
      if ($value$plusargs("SIGNATURE=%s", sig_file) &&
          $value$plusargs("SIG_BEGIN=0x%x", sig_begin) &&
          $value$plusargs("SIG_END=0x%x", sig_end)) begin
        sig_fd = $fopen(sig_file, "w");
        if (sig_fd) begin
          for (integer a = sig_begin; a < sig_end; a = a + 4)
            $fdisplay(sig_fd, "%08x", mem[a >> 2]);
          $fclose(sig_fd);
        end else begin
          $display("ERROR: could not open signature file: %s", sig_file);
        end
      end

      if (tohost_val == 32'd1) $display("RESULT: PASS");
      else                     $display("RESULT: FAIL code=%0d", tohost_val);
      $finish;
    end

    if (cycle > max_cycles) begin
      $display("RESULT: FAIL timeout");
      $finish;
    end
  end
endmodule
