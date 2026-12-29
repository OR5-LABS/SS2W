// SS2W with one clocked memory for instructions and data (256 KB, repeated over the address
// space). The retire ports show the pair that left the execute stage one cycle ago; the CSR
// outputs show the state after that pair. cosim.cpp takes A, then B.
// BTB_BITS and BTB_TAG: a small target buffer makes entries of different instructions collide.
module dut #(parameter bit STALL = 0, IRQ_EN = 1, parameter int unsigned BTB_BITS = 9, BTB_TAG = 8) (
  input wire clk, rst, input wire [2:0] irq,      // external, software, timer
  output wire        av, bv, atrap, aintr, awe, bwe,
  output wire [31:0] apc, ain, aval, bpc, bin, bval, apcw, bpcw, ars1v, ars2v, brs1v, brs2v,
  output wire [4:0]  ard, brd, ars1, ars2, brs1, brs2,
  output wire [3:0]  awmask, bwmask,              // RVFI: the instruction stored
  output logic [2:0] rmip,                        // interrupt lines when that pair executed
  output wire        irq_now,                     // an interrupt is taken in this cycle, after the pair above
  output logic [2:0] pmip,                        // lines when the core chose it
  output wire [3:0]  irq_cause, output wire [31:0] irq_pc,
  output wire        wv, output wire [31:0] wa, wd, output wire [3:0] wb,   // data write in this cycle
  output wire [31:0] c_mstatus, c_mie, c_mtvec, c_mscratch, c_mepc, c_mcause, c_mtval, output wire [63:0] c_minstret,
  output logic       perr,
  output wire        irdr);                       // fetch starts an instruction again (-DFETCH_IRDR: the fetch unit has this signal)                       // an access was started while the memory was busy
  wire [31:0] ia_e, ia_o, da, dw; wire ien, dre, dwe; wire [3:0] dbe;
  logic [31:0] memc [0:65535] /*verilator public_flat_rw*/;
  // STALL=1: every access waits a random number of cycles (none in half of the cases). Read data is there
  // in the first cycle without mem_stall, in all other cycles there is garbage.
  logic [31:0] lfsr, ire, iro, dr, iqe, iqo, dq; logic busy, ip, dp;
  always_ff @(posedge clk) lfsr <= rst ? 32'h1 : {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
  wire wait_more = STALL && lfsr[0];
  always_ff @(posedge clk) begin
    // instruction words stay until the next read; everything else is garbage
    if (rst || ien) begin ire <= 32'hDEAD_BEEF; iro <= 32'hDEAD_BEEF; end
    dr <= 32'hDEAD_BEEF;
    if (rst) begin busy <= 1'b0; ip <= 1'b0; dp <= 1'b0; perr <= 1'b0; end
    else if (busy) begin
      if (ien || dre || dwe) perr <= 1'b1;
      if (!wait_more) begin busy <= 1'b0; if (ip) begin ire <= iqe; iro <= iqo; end if (dp) dr <= dq; end
    end else if (ien || dre || dwe) begin
      ip <= ien; dp <= dre; iqe <= memc[ia_e[17:2]]; iqo <= memc[ia_o[17:2]]; dq <= memc[da[17:2]];
      if (wait_more) busy <= 1'b1;
      else begin if (ien) begin ire <= memc[ia_e[17:2]]; iro <= memc[ia_o[17:2]]; end if (dre) dr <= memc[da[17:2]]; end
    end
    if (!rst && (ia_e[2] || !ia_o[2])) perr <= 1'b1;      // even and odd word ports
    if (dwe && !rst) for (int i = 0; i < 4; i++) if (dbe[i]) memc[da[17:2]][8*i +: 8] <= dw[8*i +: 8];
  end
  assign wv = dwe && !rst, wa = da, wd = dw, wb = dbe;
  wire        fv[0:1], ftr[0:1], fit[0:1]; wire [31:0] fpcw[0:1], fr1[0:1], fr2[0:1]; wire [4:0] fa1[0:1], fa2[0:1]; wire [3:0] fwm[0:1];
  assign atrap = ftr[0], aintr = fit[0], apcw = fpcw[0], bpcw = fpcw[1], ars1 = fa1[0], ars2 = fa2[0], brs1 = fa1[1], brs2 = fa2[1];
  assign ars1v = fr1[0], ars2v = fr2[0], brs1v = fr1[1], brs2v = fr2[1], awmask = fwm[0], bwmask = fwm[1];
  ss2w_core #(.RESET_PC(32'd0), .IRQ_EN(IRQ_EN), .MEM_STALL(STALL), .BTB_BITS(BTB_BITS), .BTB_TAG(BTB_TAG)) c (.clk, .rst, .mem_stall(busy), .imem_en(ien),
    .imem_addr_e(ia_e), .imem_addr_o(ia_o), .imem_rdata_e(ire), .imem_rdata_o(iro),
    .dmem_addr(da), .dmem_re(dre), .dmem_we(dwe), .dmem_be(dbe), .dmem_wdata(dw), .dmem_rdata(dr),
    .irq_timer(irq[0]), .irq_soft(irq[1]), .irq_ext(irq[2]),
    .retA_valid(av), .retA_pc(apc), .retA_instr(ain), .retA_rd_we(awe), .retA_rd(ard), .retA_val(aval),
    .retB_valid(bv), .retB_pc(bpc), .retB_instr(bin), .retB_rd_we(bwe), .retB_rd(brd), .retB_val(bval),
    .rvfi_valid(fv), .rvfi_order(), .rvfi_insn(), .rvfi_trap(ftr), .rvfi_halt(), .rvfi_intr(fit), .rvfi_mode(), .rvfi_ixl(),
    .rvfi_rs1_addr(fa1), .rvfi_rs2_addr(fa2), .rvfi_rs1_rdata(fr1), .rvfi_rs2_rdata(fr2), .rvfi_rd_addr(), .rvfi_rd_wdata(),
    .rvfi_pc_rdata(), .rvfi_pc_wdata(fpcw), .rvfi_mem_addr(), .rvfi_mem_rmask(), .rvfi_mem_wmask(fwm), .rvfi_mem_rdata(), .rvfi_mem_wdata());
`ifdef FETCH_IRDR
  assign irdr = c.u_fetch.irdr;
`else
  assign irdr = 1'b0;
`endif
  wire ce = c.ce;
  assign irq_now = !rst && ce && c.x_trap && c.x_int, irq_cause = c.x_int_cause, irq_pc = {c.xA_pc, 1'b0};
  always_ff @(posedge clk) begin
    if (ce) rmip <= irq;
    if (c.take_irq) pmip <= irq;
  end
  assign c_mstatus = {c.u_csr.mstatus[31:13], 2'b11, c.u_csr.mstatus[10:0]};   // as software reads it
  assign c_mie = c.u_csr.mie, c_mtvec = c.u_csr.mtvec, c_mscratch = c.u_csr.mscratch, c_mepc = c.u_csr.mepc;
  assign c_mcause = c.u_csr.mcause, c_mtval = c.u_csr.mtval, c_minstret = c.u_csr.minstret;
endmodule
