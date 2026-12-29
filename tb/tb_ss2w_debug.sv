// ============================================================================
// tb_ss2w_debug.sv — self-checking RISC-V Debug-Module testbench for the
// dual-issue superscalar SS2W core (drain-to-halt, no JTAG TAP: the TB drives
// the core's dbg_* abstract-command port directly).
//
// Sequence:
//   1. Run a small program that computes x1 = 5 inside a delay loop.
//   2. Assert dbg_haltreq mid-loop  -> core drains to a boundary, halts.
//      Check: dbg_halted, dpc points inside the program (loop region), and
//      dcsr.cause == 3 (haltreq).
//   3. Abstract READ of x1          -> expect 5 (the value the program computed).
//   4. Abstract WRITE x1 = 0xABCD1234, then READ x1 back -> expect the new value.
//   5. Resume. The program leaves the delay loop and executes `sw x1,0(x4)`,
//      storing the DEBUG-WRITTEN x1 to memory. Check mem == 0xABCD1234.
//      -> proves halt + read + write + resume all work end to end.
//
// NEGATIVE CONTROL (NEG=1): SKIP the debug write. Then resume stores the
// ORIGINAL x1 (=5), and the final memory check MUST FAIL — proving the
// positive test is actually load-bearing (the debug write is what changes the
// stored value, not some incidental behaviour).
//
// Prints DEBUG: PASS / DEBUG: FAIL.
// ============================================================================
`timescale 1ns/1ps
`include "three_sipp_esr_pkg.sv"

module tb_ss2w_debug;
  import three_sipp_esr_pkg::*;

  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;

  // ---- core <-> memory wiring ----
  logic            imem_en;
  logic [XLEN-1:0] imem_addr_e, imem_addr_o, imem_rdata_e, imem_rdata_o;
  logic [XLEN-1:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic            dmem_re, dmem_we; logic [3:0] dmem_be;

  // retire trace (unused for checks, kept for visibility)
  logic            rAv, rArw, rBv, rBrw; logic [4:0] rArd, rBrd;
  logic [XLEN-1:0] rApc, rAin, rAval, rBpc, rBin, rBval;

  // ---- debug port ----
  logic            dbg_haltreq, dbg_resumereq, dbg_halted;
  logic            dbg_ar_valid, dbg_ar_write, dbg_ar_csr;
  logic [11:0]     dbg_ar_regno;
  logic [XLEN-1:0] dbg_ar_wdata, dbg_ar_rdata;
  logic            dbg_ar_done;

  ss2w_core dut (
    .clk(clk), .rst(rst),
    .imem_addr_e(imem_addr_e), .imem_addr_o(imem_addr_o), .imem_rdata_e(imem_rdata_e), .imem_rdata_o(imem_rdata_o),
    .mem_stall(1'b0), .imem_en(imem_en), .irq_timer(1'b0), .irq_soft(1'b0), .irq_ext(1'b0),
    .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_we(dmem_we),
    .dmem_be(dmem_be), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
    .retA_valid(rAv), .retA_pc(rApc), .retA_instr(rAin),
    .retA_rd_we(rArw), .retA_rd(rArd), .retA_val(rAval),
    .retB_valid(rBv), .retB_pc(rBpc), .retB_instr(rBin),
    .retB_rd_we(rBrw), .retB_rd(rBrd), .retB_val(rBval),
    .dbg_haltreq(dbg_haltreq), .dbg_resumereq(dbg_resumereq), .dbg_halted(dbg_halted),
    .dbg_ar_valid(dbg_ar_valid), .dbg_ar_write(dbg_ar_write), .dbg_ar_csr(dbg_ar_csr),
    .dbg_ar_regno(dbg_ar_regno), .dbg_ar_wdata(dbg_ar_wdata),
    .dbg_ar_rdata(dbg_ar_rdata), .dbg_ar_done(dbg_ar_done)
  );

  // ---- flat memory model ----
  //  IMEM: word-addressed at low addresses (base 0). One even and one odd word per cycle.
  //  DRAM: base 0x8000_0000. Data loads/stores hit whichever region.
  localparam int unsigned IW = 8192;                 // imem words
  localparam int unsigned DW = 8192;                 // dram words
  localparam logic [XLEN-1:0] DBASE = 32'h8000_0000;
  logic [XLEN-1:0] imem [0:IW-1];
  logic [XLEN-1:0] dram [0:DW-1];

  // clocked memories: data one cycle after the address
  wire in_dram = (dmem_addr >= DBASE) && (dmem_addr < DBASE + DW*4);
  wire [$clog2(DW)-1:0] didx = dmem_addr[$clog2(DW)+1:2] - DBASE[$clog2(DW)+1:2];
  always_ff @(posedge clk) begin
    if (imem_en) imem_rdata_e <= imem[imem_addr_e[$clog2(IW)+1:2]];
    if (imem_en) imem_rdata_o <= imem[imem_addr_o[$clog2(IW)+1:2]];
    dmem_rdata   <= in_dram ? dram[didx] : 32'h0;
  end

  wire [XLEN-1:0] cur = dram[didx];
  wire [XLEN-1:0] merged = {dmem_be[3]?dmem_wdata[31:24]:cur[31:24],
                            dmem_be[2]?dmem_wdata[23:16]:cur[23:16],
                            dmem_be[1]?dmem_wdata[15:8] :cur[15:8],
                            dmem_be[0]?dmem_wdata[7:0]  :cur[7:0]};
  always_ff @(posedge clk) begin
    if (dmem_we && in_dram) dram[didx] <= merged;
  end

  // ==========================================================================
  // Abstract-command helpers (drive the core's debug port directly).
  //   ar_read : hold ar_valid until dbg_ar_done, sample rdata, drop valid.
  //   ar_write: single-cycle write command, then drop valid.
  // ==========================================================================
  integer errors = 0, i;
  integer NEG;

  task automatic ar_read(input [11:0] regno, input bit is_csr, output [31:0] data);
    integer guard;
    begin
      @(posedge clk);
      dbg_ar_regno = regno; dbg_ar_csr = is_csr; dbg_ar_write = 1'b0;
      dbg_ar_valid = 1'b1;
      guard = 0;
      // wait for completion pulse (rdata is valid combinationally while valid held)
      while (!dbg_ar_done && guard < 50) begin @(posedge clk); guard = guard + 1; end
      data = dbg_ar_rdata;
      dbg_ar_valid = 1'b0; @(posedge clk);
    end
  endtask

  task automatic ar_write(input [11:0] regno, input bit is_csr, input [31:0] data);
    integer guard;
    begin
      @(posedge clk);
      dbg_ar_regno = regno; dbg_ar_csr = is_csr; dbg_ar_write = 1'b1;
      dbg_ar_wdata = data; dbg_ar_valid = 1'b1;
      guard = 0;
      while (!dbg_ar_done && guard < 50) begin @(posedge clk); guard = guard + 1; end
      dbg_ar_valid = 1'b0; dbg_ar_write = 1'b0; @(posedge clk);
    end
  endtask

  task automatic check(input [255:0] name, input [31:0] got, input [31:0] exp);
    begin
      if (got !== exp) begin
        $display("[DBG] FAIL %0s: got %08x exp %08x", name, got, exp); errors = errors + 1;
      end else $display("[DBG] ok   %0s = %08x", name, got);
    end
  endtask

  // ==========================================================================
  // EBREAK-to-debug flow: prove an EBREAK with dcsr.ebreakm set enters debug
  // mode (dpc = the ebreak's own PC, dcsr.cause = 1) rather than trapping.
  //   - haltreq-halt the delay loop, abstract-write dcsr.ebreakm=1, resume.
  //   - the core runs on and executes the EBREAK -> re-enters debug at the
  //     ebreak PC with cause==1. Overwrite x1, resume; the following sw stores
  //     the debug-written value.  NEGATIVE angle: cause MUST read 1 (ebreak),
  //     distinct from the haltreq cause 3 checked in the main flow.
  // ==========================================================================
  task automatic ebreak_flow;
    reg [31:0] c, dp, x1v, mv; integer w;
    begin
      for (i = 0; i < IW; i++) imem[i] = 32'h00000013;
      for (i = 0; i < DW; i++) dram[i] = 32'h0;
      imem[0] = 32'h00700093;   // addi x1,x0,7
      imem[1] = 32'h80000237;   // lui  x4,0x80000
      imem[2] = 32'h02800393;   // addi x7,x0,40      (delay)
      imem[3] = 32'hfff38393;   // addi x7,x7,-1       (loop @0x0c)
      imem[4] = 32'hfe039ee3;   // bne  x7,x0,-4
      imem[5] = 32'h00100073;   // ebreak              (@0x14)
      imem[6] = 32'h00122023;   // sw   x1,0(x4)       (@0x18, after resume)
      imem[7] = 32'h0000006f;   // jal  x0,0           (@0x1c spin)

      dbg_haltreq=0; dbg_resumereq=0; dbg_ar_valid=0; dbg_ar_write=0;
      dbg_ar_csr=0; dbg_ar_regno=0; dbg_ar_wdata=0;
      rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
      repeat (10) @(posedge clk);

      // halt in the delay loop, arm dcsr.ebreakm, resume
      dbg_haltreq = 1'b1; w = 0;
      while (!dbg_halted && w < 100) begin @(posedge clk); w = w + 1; end
      if (!dbg_halted) begin $display("[DBG] FAIL: no halt (ebrk arm)"); errors=errors+1; end
      ar_write(12'h7b0, 1'b1, 32'h0000_8000);   // dcsr.ebreakm (bit15) = 1
      dbg_haltreq = 1'b0; repeat (2) @(posedge clk);
      dbg_resumereq = 1'b1; repeat (2) @(posedge clk); dbg_resumereq = 1'b0;
      w = 0; while (dbg_halted && w < 50) begin @(posedge clk); w = w + 1; end

      // the core now runs into the EBREAK and re-enters debug on its own
      w = 0; while (!dbg_halted && w < 200) begin @(posedge clk); w = w + 1; end
      if (!dbg_halted) begin $display("[DBG] FAIL: ebreak did not halt core"); errors=errors+1; end
      else $display("[DBG] ok   ebreak re-entered debug after %0d cyc", w);

      ar_read(12'h7b1, 1'b1, dp);
      check("ebreak dpc (== 0x14)", dp, 32'h0000_0014);
      ar_read(12'h7b0, 1'b1, c);
      check("dcsr.cause(ebreak=1)", (c >> 6) & 32'h7, 32'd1);
      ar_read(12'd1, 1'b0, x1v);
      check("x1 at ebreak (== 7)", x1v, 32'd7);

      // overwrite x1, resume past the ebreak; sw stores the debug value
      ar_write(12'd1, 1'b0, 32'h0BADF00D);
      // step dpc past the ebreak so resume does not re-trigger it
      ar_write(12'h7b1, 1'b1, 32'h0000_0018);
      repeat (2) @(posedge clk);
      dbg_resumereq = 1'b1; repeat (2) @(posedge clk); dbg_resumereq = 1'b0;
      w = 0; while (dbg_halted && w < 50) begin @(posedge clk); w = w + 1; end
      if (dbg_halted) begin $display("[DBG] FAIL: no resume past ebreak"); errors=errors+1; end
      else $display("[DBG] ok   resumed past ebreak");
      repeat (60) @(posedge clk);
      mv = dram[0];
      check("ebreak: mem == debug x1", mv, 32'h0BADF00D);

      if (errors == 0) $display("DEBUG: PASS");
      else             $display("DEBUG: FAIL (%0d errors)", errors);
    end
  endtask

  reg [31:0] rdx1, dpc_v, dcsr_v, memv;
  integer waited, EBRK;

  initial begin
    if (!$value$plusargs("NEG=%d", NEG))  NEG = 0;
    if (!$value$plusargs("EBRK=%d", EBRK)) EBRK = 0;
    if (EBRK) begin ebreak_flow(); $finish; end

    // program: compute x1=5 in a delay loop, then sw x1,0(x4); spin.
    for (i = 0; i < IW; i++) imem[i] = 32'h00000013;   // NOP fill
    for (i = 0; i < DW; i++) dram[i] = 32'h0;
    imem[0] = 32'h00500093;   // addi x1,x0,5
    imem[1] = 32'h80000237;   // lui  x4,0x80000     (x4 = 0x8000_0000)
    imem[2] = 32'h01e00393;   // addi x7,x0,30       (delay counter)
    imem[3] = 32'hfff38393;   // addi x7,x7,-1        (loop d @0x0c)
    imem[4] = 32'hfe039ee3;   // bne  x7,x0,d         (-> 0x0c)
    imem[5] = 32'h00122023;   // sw   x1,0(x4)
    imem[6] = 32'h0000006f;   // jal  x0,0            (spin @0x18)

    dbg_haltreq=0; dbg_resumereq=0; dbg_ar_valid=0; dbg_ar_write=0;
    dbg_ar_csr=0; dbg_ar_regno=0; dbg_ar_wdata=0;

    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;

    // let the program spin up and enter the delay loop
    repeat (12) @(posedge clk);

    // ---- 2. halt request ----
    dbg_haltreq = 1'b1;
    waited = 0;
    while (!dbg_halted && waited < 100) begin @(posedge clk); waited = waited + 1; end
    if (!dbg_halted) begin $display("[DBG] FAIL: core did not halt"); errors = errors + 1; end
    else $display("[DBG] ok   core halted after %0d cyc", waited);

    // dpc must point inside the program (loop / near it), not garbage
    ar_read(12'h7b1, 1'b1, dpc_v);
    if (dpc_v > 32'h20) begin
      $display("[DBG] FAIL: dpc=%08x outside program", dpc_v); errors = errors + 1;
    end else $display("[DBG] ok   dpc = %08x (inside program)", dpc_v);

    // dcsr.cause must be 3 (haltreq)
    ar_read(12'h7b0, 1'b1, dcsr_v);
    check("dcsr.cause(haltreq=3)", (dcsr_v >> 6) & 32'h7, 32'd3);

    // ---- 3. abstract read of x1 (program computed 5) ----
    ar_read(12'd1, 1'b0, rdx1);
    check("read x1 (== 5)", rdx1, 32'd5);

    // ---- 4. abstract write x1, then read back ----
    if (NEG == 0) begin
      ar_write(12'd1, 1'b0, 32'hABCD_1234);
      ar_read (12'd1, 1'b0, rdx1);
      check("read-back x1 (written)", rdx1, 32'hABCD_1234);
    end else begin
      $display("[DBG] NEG: skipping debug write of x1 (expect final mem check to FAIL)");
    end

    // ---- 5. resume; program stores x1 to mem[0x8000_0000] ----
    // drop haltreq FIRST (else dbg_freeze re-arms halt_req the moment dbg_mode
    // clears and the core re-halts immediately), then pulse resumereq.
    dbg_haltreq   = 1'b0; repeat (2) @(posedge clk);
    dbg_resumereq = 1'b1; repeat (2) @(posedge clk); dbg_resumereq = 1'b0;
    waited = 0;
    while (dbg_halted && waited < 50) begin @(posedge clk); waited = waited + 1; end
    if (dbg_halted) begin $display("[DBG] FAIL: core did not resume"); errors = errors + 1; end
    else $display("[DBG] ok   core resumed");

    // let the loop finish and the store land
    repeat (300) @(posedge clk);
    memv = dram[0];   // dram[0] <- addr 0x8000_0000
    check("mem[x4] == debug-written x1", memv, 32'hABCD_1234);

    if (errors == 0) $display("DEBUG: PASS");
    else             $display("DEBUG: FAIL (%0d errors)", errors);
    $finish;
  end

  initial begin #500000; $display("DEBUG: FAIL (timeout)"); $finish; end
endmodule
