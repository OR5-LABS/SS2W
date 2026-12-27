// ============================================================================
// ss2w_core.sv — RV32IM 2-way IN-ORDER SUPERSCALAR, PIPELINED (F | X | W).
//
// SS2W is the OR5 family's superscalar throughput
// class — the archetype of Western Digital SweRV EH1 (dual-issue in-order).
// v2 re-hosts dual-issue on a real 3-stage pipeline (was a multi-cycle base,
// which capped it below the scalar cores). Now it fetches an aligned pair every
// cycle with no fetch bubble and sustains up to 2 IPC.
//
//   F : fetch {i0@pc, i1@pc+4}; decide pairing combinationally (see below);
//       advance pc by 8 (paired) or 4 (single).
//   X : decode both lanes, read 4 regs (W->X forwarded), execute lane A (full:
//       ALU/branch/jump/load-addr/store/CSR/M/trap) and lane B (simple ALU);
//       resolve redirect in lane A (1-cycle flush).
//   W : lane-A memory access + writeback; lane-B writeback. Retire A then B.
//
// Lane B (companion) issues with A iff, at fetch: B is a simple register-writing
// ALU op (OP/OP-IMM/LUI/AUIPC), there is no intra-bundle RAW (B.rs==A.rd) or WAW
// (B.rd==A.rd), and A is not a multi-cycle M op. Lane A never depends on B (B is
// younger). If A redirects (taken branch/jump/trap), B is squashed. In-order
// issue + in-order retire => the retire stream is exact program order, verified
// by the SAME golden co-simulation as every other OR5 core.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module ss2w_core
  import three_sipp_esr_pkg::*;
#(
  parameter logic [XLEN-1:0] RESET_PC = 32'h0000_0000
)(
  input  logic              clk,
  input  logic              rst,
  output logic [XLEN-1:0]   imem_addr,
  input  logic [XLEN-1:0]   imem_rdata,    // word @ pc
  input  logic [XLEN-1:0]   imem_rdata2,   // word @ pc+4
  output logic [XLEN-1:0]   dmem_addr,
  output logic              dmem_re,
  output logic              dmem_we,
  output logic [3:0]        dmem_be,
  output logic [XLEN-1:0]   dmem_wdata,
  input  logic [XLEN-1:0]   dmem_rdata,
  // dual retire trace (lane A then lane B = program order)
  output logic              retA_valid, output logic [XLEN-1:0] retA_pc, retA_instr,
  output logic              retA_rd_we, output logic [4:0] retA_rd, output logic [XLEN-1:0] retA_val,
  output logic              retB_valid, output logic [XLEN-1:0] retB_pc, retB_instr,
  output logic              retB_rd_we, output logic [4:0] retB_rd, output logic [XLEN-1:0] retB_val
`ifdef RISCV_DEBUG
  // ---- RISC-V external debug (minimal DM abstract-command port) ------------
  // A halt/resume + abstract-command interface, driven directly by the SoC/DM
  // (no JTAG TAP in this build — the TB drives these signals). Fully gated by
  // RISCV_DEBUG so the compliance/SoC build is byte-for-byte unaffected.
  ,
  input  logic              dbg_haltreq,    // request entry to debug mode
  input  logic              dbg_resumereq,  // request resume from debug mode
  output logic              dbg_halted,     // 1 = core parked in debug mode
  input  logic              dbg_ar_valid,   // abstract command strobe (while halted)
  input  logic              dbg_ar_write,   // 1 = write GPR/CSR, 0 = read
  input  logic              dbg_ar_csr,     // 1 = CSR access, 0 = GPR access
  input  logic [11:0]       dbg_ar_regno,   // GPR (0..31) or CSR number
  input  logic [XLEN-1:0]   dbg_ar_wdata,   // write data
  output logic [XLEN-1:0]   dbg_ar_rdata,   // read data (valid with dbg_ar_done)
  output logic              dbg_ar_done     // 1-cycle completion pulse
`endif
`ifdef RISCV_FORMAL
  // ---- RVFI retirement port: 2 in-order channels (A = older, B = younger) ----
  // Standard riscv-formal per-channel shape. SS2W retires up to 2 ops/cycle
  // (lane A then lane B in program order); channel A carries lane A, channel B
  // carries lane B. rvfi_order is a single monotonic counter incremented by the
  // number of ops actually retired that cycle: order[A]=N, order[B]=N+1.
  ,
  output logic              rvfi_valid    [0:1],
  output logic [63:0]       rvfi_order    [0:1],
  output logic [31:0]       rvfi_insn     [0:1],
  output logic              rvfi_trap     [0:1],
  output logic              rvfi_halt     [0:1],
  output logic              rvfi_intr     [0:1],
  output logic [1:0]        rvfi_mode     [0:1],
  output logic [1:0]        rvfi_ixl      [0:1],
  output logic [4:0]        rvfi_rs1_addr [0:1],
  output logic [4:0]        rvfi_rs2_addr [0:1],
  output logic [XLEN-1:0]   rvfi_rs1_rdata[0:1],
  output logic [XLEN-1:0]   rvfi_rs2_rdata[0:1],
  output logic [4:0]        rvfi_rd_addr  [0:1],
  output logic [XLEN-1:0]   rvfi_rd_wdata [0:1],
  output logic [XLEN-1:0]   rvfi_pc_rdata [0:1],
  output logic [XLEN-1:0]   rvfi_pc_wdata [0:1],
  output logic [XLEN-1:0]   rvfi_mem_addr [0:1],
  output logic [3:0]        rvfi_mem_rmask[0:1],
  output logic [3:0]        rvfi_mem_wmask[0:1],
  output logic [XLEN-1:0]   rvfi_mem_rdata[0:1],
  output logic [XLEN-1:0]   rvfi_mem_wdata[0:1]
`endif
);
  // A-extension opcode (0101111); not in the shared pkg so define it locally.
  localparam logic [6:0] OP_AMO = 7'b0101111;

  // Branch-predictor sizing (gshare BHT + direct-mapped BTB + RAS). Default ON;
  // set BPRED=0 for the static predict-not-taken baseline. A misprediction is
  // always corrected by the X-stage redirect below, so the predictor is a pure
  // performance optimization — architectural results are identical either way:
  // ./run_isa.sh gives 56 passed / 0 failed with BPRED=1 and with BPRED=0, and
  // ./run_tests.sh passes in both configurations.
  localparam bit          BPRED    = 1'b1;
  localparam int unsigned BHT_BITS = 8;    // 2^8 = 256 2-bit gshare counters
  localparam int unsigned BTB_BITS = 6;    // 2^6 = 64 direct-mapped BTB entries
  localparam int unsigned GHR_BITS = 8;    // global history length

  // ==========================================================================
  // F stage — RVC-aware fetch + combinational pairing decision
  //
  // C-extension: PC is halfword-granular (pc[1] may be set). imem_addr is the
  // word-aligned base, and the SoC returns word@base (imem_rdata) and word@base+4
  // (imem_rdata2), so a 32-bit instr that straddles the word boundary (starts at
  // the odd halfword) is fully available in one cycle — no straddle stall needed.
  //   - i0h = the halfword at PC. If it is a compressed op, expand it (len=2).
  //   - Otherwise i0 is the 32-bit word at PC (possibly straddling), len=4.
  // Dual-issue is used ONLY when PC is word-aligned and BOTH i0 and the next word
  // are full 32-bit (non-compressed) instructions; any compressed op falls back
  // to single-issue with a 2-byte PC advance. All datapath downstream is unchanged.
  // ==========================================================================
  logic [XLEN-1:0] pc;
  assign imem_addr = {pc[XLEN-1:2], 2'b00};

  // halfword at PC, and the 32-bit word starting at PC (straddle-assembled)
  wire [15:0] f_i0h  = pc[1] ? imem_rdata[31:16] : imem_rdata[15:0];
  wire [31:0] f_word = pc[1] ? {imem_rdata2[15:0], imem_rdata[31:16]} : imem_rdata;
  // decompress the halfword at PC
  wire [31:0] c_i0_exp; wire c_i0_comp, c_i0_ill;
  three_sipp_esr_rvc u_rvc0 (.instr16(f_i0h), .instr32(c_i0_exp),
                      .is_compressed(c_i0_comp), .decomp_illegal(c_i0_ill));
  // i0 = expanded compressed (illegal comp -> 0 so the base decoder traps) or the
  // 32-bit word; its length steers the PC advance.
  wire [XLEN-1:0] i0    = c_i0_comp ? (c_i0_ill ? 32'h0 : c_i0_exp) : f_word;
  wire [2:0]      i0len = c_i0_comp ? 3'd2 : 3'd4;
  // pairing candidate word at PC+4 (only meaningful for the aligned-32b fast path)
  wire [XLEN-1:0] i1 = imem_rdata2;
  // whether i1 (word @ pc+4) is itself a full 32-bit op (bits[1:0]==11)
  wire            f_i1_is32 = (i1[1:0]==2'b11);

  // minimal fetch-time decode of the pair (issue decision only)
  wire [6:0] f_a_op = i0[6:0];
  wire       f_a_is_md = (f_a_op==OP_OP) && (i0[31:25]==7'b0000001);
  wire       f_a_writes = (f_a_op==OP_LUI)||(f_a_op==OP_AUIPC)||(f_a_op==OP_JAL)||
                          (f_a_op==OP_JALR)||(f_a_op==OP_LOAD)||(f_a_op==OP_OPIMM)||
                          (f_a_op==OP_OP)||(f_a_op==OP_AMO)||((f_a_op==OP_SYSTEM)&&(i0[14:12]!=3'b000));
  wire [4:0] f_a_rd = i0[11:7];
  wire [6:0] f_b_op = i1[6:0];
  // Lane B has no illegal-instruction check: only encodings that exist may go there.
  wire       f_b_f7z      = (i1[31:25]==7'b0000000);
  wire       f_b_f7s      = (i1[31:25]==7'b0100000);                       // SUB, SRA, SRAI
  wire       f_b_is_op    = (f_b_op==OP_OP) && (f_b_f7z || (f_b_f7s && (i1[14:12]==3'b000 || i1[14:12]==3'b101)));
  wire       f_b_is_opimm = (f_b_op==OP_OPIMM) && ((i1[13:12]!=2'b01) || f_b_f7z || (f_b_f7s && i1[14]));
  wire       f_b_simple   = f_b_is_op | f_b_is_opimm | (f_b_op==OP_LUI) | (f_b_op==OP_AUIPC);
  wire       f_b_uses_rs1 = f_b_is_op | f_b_is_opimm;
  wire       f_b_uses_rs2 = f_b_is_op;
  wire [4:0] f_b_rs1=i1[19:15], f_b_rs2=i1[24:20], f_b_rd=i1[11:7];
  wire f_raw = f_a_writes && (f_a_rd!=5'd0) &&
               ((f_b_uses_rs1 && f_b_rs1==f_a_rd) || (f_b_uses_rs2 && f_b_rs2==f_a_rd));
  wire f_waw = f_a_writes && (f_a_rd!=5'd0) && (f_b_rd==f_a_rd) && (f_b_rd!=5'd0);
  // Only dual-issue when PC is word-aligned and BOTH slots are full 32-bit ops
  // (no compressed op involved); otherwise fall back to single-issue.
  wire f_can_pair = (pc[1]==1'b0) && !c_i0_comp && f_i1_is32;
  // SYSTEM goes alone, so that a write to minstret counts from the next instruction on.
  wire f_pair_raw = f_can_pair && f_b_simple && !f_a_is_md && (f_a_op!=OP_SYSTEM) && !f_raw && !f_waw;

  // ==========================================================================
  // Branch predictor — gshare BHT (2-bit counters) + direct-mapped BTB + RAS.
  //
  // Only LANE A can be a control-flow instruction: lane B is admitted to the
  // pair only when it is a simple register-writing ALU op (OP/OP-IMM/LUI/AUIPC
  // — see f_b_simple), never a branch/jump. So prediction is a single-slot
  // lookup on lane A at `pc` over the RVC-expanded instruction word `i0`.
  //
  // Lookup is combinational at F; update is at X (commitA), where lane A's
  // branch/jal already resolves. The prediction (taken? + target + GHR
  // snapshot) rides the F/X register to X, where a mismatch against the actual
  // next-PC triggers the existing redirect (flush + refetch) — so results stay
  // exact. HALFWORD-GRANULAR indexing (pc[1] included) mirrors three_sipp_esr: with
  // RVC a 4-byte branch can sit at a 2-byte-aligned PC, so pc[1] must be in the
  // index or a neighbouring op aliases the branch's entry.
  // ==========================================================================
  localparam int unsigned BHT_ENTRIES = (1 << BHT_BITS);
  localparam int unsigned BTB_ENTRIES = (1 << BTB_BITS);
  localparam int unsigned BTB_TAGW    = XLEN - BTB_BITS - 1;   // tag = pc[31:BTB_BITS+1]

  logic [1:0]           bht [0:BHT_ENTRIES-1];   // 2-bit saturating counters
  logic                 btb_valid [0:BTB_ENTRIES-1];
  logic [BTB_TAGW-1:0]  btb_tag   [0:BTB_ENTRIES-1];
  logic [XLEN-1:0]      btb_tgt   [0:BTB_ENTRIES-1];
  logic                 btb_isjal [0:BTB_ENTRIES-1];
  logic [GHR_BITS-1:0]  ghist;                    // global history register

  // ---- IF-stage prediction lookup (lane A @ pc) ----------------------------
  wire [BHT_BITS-1:0] bht_rd_idx = pc[BHT_BITS:1] ^ ghist[BHT_BITS-1:0];
  wire [BTB_BITS-1:0] btb_rd_idx = pc[BTB_BITS:1];
  wire [BTB_TAGW-1:0] btb_rd_tag = pc[XLEN-1:BTB_BITS+1];
  wire                btb_hit    = BPRED && btb_valid[btb_rd_idx] &&
                                   (btb_tag[btb_rd_idx] == btb_rd_tag);
  wire                bht_taken  = bht[bht_rd_idx][1];   // MSB of 2-bit counter
  // Predict taken when the BTB has a target and either it's an unconditional
  // (JAL) entry or the gshare counter says taken.
  wire                predict_taken  = btb_hit && (btb_isjal[btb_rd_idx] || bht_taken);
  wire [XLEN-1:0]     predict_target = btb_tgt[btb_rd_idx];

  // ---- Return Address Stack (RAS) — predicts function returns (JALR ra) -----
  // BTB can't predict register-indirect JALR targets; the RAS pushes the return
  // address on a call (rd = x1/x5) and pops it on a return (JALR, rs1 = x1/x5,
  // rd not a link reg). Correctness-safe: X always computes the real jalr target
  // and corrects any misprediction, so a stale RAS only costs accuracy.
  localparam int unsigned RAS_N = 8, RAS_PW = 3;
  logic [XLEN-1:0]   ras [0:RAS_N-1];
  logic [RAS_PW-1:0] ras_ptr;          // next-free slot; top = ras_ptr-1
  logic [RAS_PW:0]   ras_cnt;          // occupancy (for validity)
  wire  [RAS_PW-1:0] ras_top_idx = ras_ptr - 1'b1;
  wire               ras_valid   = (ras_cnt != 0);
  wire [6:0] f_op  = i0[6:0];
  wire [4:0] f_rd  = i0[11:7];
  wire [4:0] f_rs1 = i0[19:15];
  wire f_rd_link   = (f_rd  == 5'd1) || (f_rd  == 5'd5);
  wire f_rs1_link  = (f_rs1 == 5'd1) || (f_rs1 == 5'd5);
  wire f_is_jalr   = (f_op == OP_JALR);
  wire f_is_jal    = (f_op == OP_JAL);
  wire f_is_ret    = BPRED && f_is_jalr && f_rs1_link && !f_rd_link;   // pop
  wire f_is_call   = BPRED && (f_is_jal || f_is_jalr) && f_rd_link;    // push
  // returns predict from the RAS top; everything else keeps the BTB/BHT prediction
  wire               ras_predict      = f_is_ret && ras_valid;
  wire               predict_taken_f  = ras_predict ? 1'b1 : predict_taken;
  wire [XLEN-1:0]    predict_target_f = ras_predict ? ras[ras_top_idx] : predict_target;

  // A predicted-taken lane A steers the NEXT fetch to the target and squashes
  // lane B (it is on the fall-through, i.e. wrong, path). So never pair when
  // lane A is predicted taken.
  wire f_pred_taken = BPRED && predict_taken_f;
  wire f_pair = f_pair_raw && !f_pred_taken;

  // ==========================================================================
  // F/X pipeline register
  // ==========================================================================
  logic            fx_valid, fx_pair;
  logic [XLEN-1:0] fx_pc, fx_i0, fx_i1;
  logic [2:0]      fx_i0len;   // length of lane-A instr (2 for RVC, else 4)
  // prediction carried F->X for lane A (the only lane that can redirect)
  logic                fx_pred_taken;
  logic [XLEN-1:0]     fx_pred_target;
  logic [GHR_BITS-1:0] fx_ghist;

  logic            redirect, md_stall;
  logic [XLEN-1:0] redirect_target;
  logic            mem_beat_stall;   // W is doing the 1st of two misaligned beats
  logic            beat2;            // registered: W drives the 2nd beat
  logic [31:0]     ld_w0;            // captured word0 of a misaligned access

  // ==========================================================================
  // RISC-V external debug — halt / abstract GPR (+CSR) access / resume.
  //
  // Minimal-but-real Debug Module core support, fully gated by RISCV_DEBUG so
  // the compliance/SoC build is unaffected. Mechanism:
  //  - dbg_haltreq (or an ebreak while dcsr.ebreakm) arms halt_req. Once the
  //    pipeline reaches an instruction boundary (both stages idle => drained),
  //    the core enters dbg_mode: it stops fetching/retiring, saves the current
  //    PC to dpc, and records dcsr.cause (3=haltreq, 1=ebreak).
  //  - While halted, an abstract command reads/writes any GPR by stealing the
  //    lane-A regfile read port (dbg read) or the lane-A write port (dbg write),
  //    and reads/writes the local debug CSRs dcsr(0x7b0)/dpc(0x7b1).
  //  - dbg_resumereq clears dbg_mode; the frozen pc is dpc, so fetch continues
  //    exactly where it halted, with any debug-written register value in effect.
  // Only the DEBUG-gated wires below feed a `dbg_freeze that stops the pipe.
  // ==========================================================================
`ifdef RISCV_DEBUG
  logic            dbg_mode;         // parked in debug mode
  logic            halt_req;         // halt pending; enter dbg_mode at next boundary
  logic [XLEN-1:0] dpc;              // saved PC (resume target)
  logic [XLEN-1:0] dpc_cap;          // captured resume PC for an ebreak halt
  logic            dpc_cap_valid;    // 1 => use dpc_cap (ebreak) instead of live pc
  logic            dcsr_ebreakm;     // ebreak-in-M enters debug when set
  logic [2:0]      dcsr_cause;       // 1=ebreak, 3=haltreq
  logic            dbg_ar_busy;      // 1 while an abstract command is in flight
  assign dbg_halted = dbg_mode;
  // dcsr read value (debugver=4, prv=11)
  wire [XLEN-1:0] dcsr_val = {4'd4, 12'd0, dcsr_ebreakm, 6'd0, dcsr_cause, 3'd0, 1'b0, 2'b11};
  // abstract command fires this cycle (edge-detected via busy)
  wire            dbg_do     = dbg_mode && dbg_ar_valid && !dbg_ar_busy;
  wire            dbg_gpr_we = dbg_do && dbg_ar_write && !dbg_ar_csr && (dbg_ar_regno[4:0]!=5'd0);
  // pipeline freeze: while halting/halted, or a haltreq seen before we latch it.
  // ebreak_to_debug is declared further down (needs the X-stage decode) — forward
  // reference it here via a signal set in the debug controller.
  logic           ebreak_to_debug;  // an ebreak in X wants to enter debug (this cycle)
  wire            dbg_freeze = dbg_mode | halt_req | (dbg_haltreq & ~dbg_mode) | ebreak_to_debug;
  wire            dbg_resume_now = dbg_mode & dbg_resumereq;
`else
  wire            dbg_freeze = 1'b0;
  wire            dbg_resume_now = 1'b0;
`endif

  always_ff @(posedge clk) begin
    if (rst) begin
      pc <= RESET_PC; fx_valid <= 1'b0; fx_pair <= 1'b0;
      fx_pred_taken <= 1'b0; ras_ptr <= '0; ras_cnt <= '0;
    end else if (dbg_resume_now) begin
`ifdef RISCV_DEBUG
      pc <= dpc;
`endif
      fx_valid <= 1'b0;                           // resume: refetch from saved dpc
    end else if (redirect) begin
      pc <= redirect_target; fx_valid <= 1'b0;   // flush wrong-path fetch
    end else if (md_stall || mem_beat_stall) begin
      // hold pc / FX while lane A's multi-cycle op or a misaligned 2nd beat runs
    end else if (dbg_freeze) begin
      // halting/halted: stop fetch, hold pc. After the two cases above, so that a halt
      // request loses neither a redirect nor the instruction that waits in X.
      fx_valid <= 1'b0;
    end else begin
      fx_valid       <= 1'b1;
      fx_pc          <= pc;
      fx_i0          <= i0;
      fx_i1          <= i1;
      fx_pair        <= f_pair;
      fx_i0len       <= i0len;
      fx_pred_taken  <= f_pred_taken;
      fx_pred_target <= predict_target_f;
      fx_ghist       <= ghist;
      // Next fetch PC: predicted target if lane A is predicted taken; else the
      // fall-through — advance 8 when paired, else by lane A's length (2 RVC / 4).
      pc <= f_pred_taken ? predict_target_f
                         : (pc + (f_pair ? 32'd8 : {29'd0, i0len}));
      // RAS maintenance at fetch (call pushes return addr, return pops). f_is_call
      // and f_is_ret are mutually exclusive (ret requires rd not a link reg).
      if (f_is_call) begin
        ras[ras_ptr] <= pc + {29'd0, i0len};
        ras_ptr <= ras_ptr + 1'b1;
        if (ras_cnt != RAS_N) ras_cnt <= ras_cnt + 1'b1;   // saturate
      end else if (f_is_ret && ras_valid) begin
        ras_ptr <= ras_ptr - 1'b1;
        ras_cnt <= ras_cnt - 1'b1;
      end
    end
  end

  // ==========================================================================
  // X stage — lane A full decode
  // ==========================================================================
  wire [6:0] aop=fx_i0[6:0]; wire [2:0] af3=fx_i0[14:12]; wire [6:0] af7=fx_i0[31:25];
  wire [4:0] ars1=fx_i0[19:15], ars2=fx_i0[24:20], ard=fx_i0[11:7];
  wire [4:0] ashamt=fx_i0[24:20]; wire [11:0] asys=fx_i0[31:20];
  logic [XLEN-1:0] aimm_i,aimm_s,aimm_b,aimm_u,aimm_j,a_imm;
  three_sipp_esr_immgen u_imm_a (.instr(fx_i0),
    .imm_i(aimm_i),.imm_s(aimm_s),.imm_b(aimm_b),.imm_u(aimm_u),.imm_j(aimm_j));

  wire [4:0] brs1=fx_i1[19:15], brs2=fx_i1[24:20], brd=fx_i1[11:7], bshamt=fx_i1[24:20];

  // ---- register file (4R/2W) + W->X forwarding ----------------------------
  logic [XLEN-1:0] ard1, ard2, brd1, brd2;   // raw regfile reads
  logic            wA_we, wB_we;
  logic [4:0]      xwA_rd, xwB_rd;
  logic [XLEN-1:0] wA_val, wB_val;

`ifdef RISCV_DEBUG
  // While halted, an abstract GPR read steals lane-A read port ra1a; an abstract
  // GPR write steals lane-A write port A (the pipeline is drained so both are idle).
  wire [4:0]      rf_ra1a = (dbg_mode && dbg_ar_valid && !dbg_ar_csr) ? dbg_ar_regno[4:0] : ars1;
  wire            rf_wea  = dbg_gpr_we | wA_we;
  wire [4:0]      rf_waa  = dbg_gpr_we ? dbg_ar_regno[4:0] : xwA_rd;
  wire [XLEN-1:0] rf_wda  = dbg_gpr_we ? dbg_ar_wdata      : wA_val;
`else
  wire [4:0]      rf_ra1a = ars1;
  wire            rf_wea  = wA_we;
  wire [4:0]      rf_waa  = xwA_rd;
  wire [XLEN-1:0] rf_wda  = wA_val;
`endif
  ss2w_regfile u_rf(.clk(clk),
    .ra1a(rf_ra1a),.ra2a(ars2),.rd1a(ard1),.rd2a(ard2),
    .ra1b(brs1),.ra2b(brs2),.rd1b(brd1),.rd2b(brd2),
    .wea(rf_wea),.web(wB_we),.waa(rf_waa),.wab(xwB_rd),.wda(rf_wda),.wdb(wB_val));

  // forward the most-recent W-stage writer (B younger than A) — explicit muxes
  // (continuous assigns so the sensitivity covers the wA/wB write signals).
  wire fwdB_a1 = wB_we && (ars1!=5'd0) && (xwB_rd==ars1);
  wire fwdA_a1 = wA_we && (ars1!=5'd0) && (xwA_rd==ars1);
  wire fwdB_a2 = wB_we && (ars2!=5'd0) && (xwB_rd==ars2);
  wire fwdA_a2 = wA_we && (ars2!=5'd0) && (xwA_rd==ars2);
  wire fwdB_b1 = wB_we && (brs1!=5'd0) && (xwB_rd==brs1);
  wire fwdA_b1 = wA_we && (brs1!=5'd0) && (xwA_rd==brs1);
  wire fwdB_b2 = wB_we && (brs2!=5'd0) && (xwB_rd==brs2);
  wire fwdA_b2 = wA_we && (brs2!=5'd0) && (xwA_rd==brs2);
  wire [XLEN-1:0] op1a = fwdB_a1 ? wB_val : fwdA_a1 ? wA_val : ard1;
  wire [XLEN-1:0] op2a = fwdB_a2 ? wB_val : fwdA_a2 ? wA_val : ard2;
  wire [XLEN-1:0] op1b = fwdB_b1 ? wB_val : fwdA_b1 ? wA_val : brd1;
  wire [XLEN-1:0] op2b = fwdB_b2 ? wB_val : fwdA_b2 ? wA_val : brd2;

  // ---- lane A control decode ----------------------------------------------
  alu_op_e a_alu_op; br_op_e a_br_op; md_op_e a_md_op; wb_sel_e a_wb_sel;
  logic a_use_pc,a_use_imm,a_reg_we,a_mem_re,a_mem_we,a_mem_uns;
  logic [1:0] a_mw; logic a_is_branch,a_is_jal,a_is_jalr,a_is_md,a_is_csr;
  logic a_ecall,a_ebreak,a_mret,a_illegal,a_uses_rs2;
  // A-extension (lane A only): decode from the AMO opcode. funct5 = instr[31:27].
  logic a_is_amo;   // set in the decode always_comb; derived flags are wires below.
  always_comb begin
    a_alu_op=ALU_ADD;a_br_op=BR_NONE;a_md_op=MD_MUL;a_wb_sel=WB_ALU;
    a_use_pc=0;a_use_imm=1;a_reg_we=0;a_mem_re=0;a_mem_we=0;a_mw=2'd2;a_mem_uns=0;
    a_is_branch=0;a_is_jal=0;a_is_jalr=0;a_is_md=0;a_is_csr=0;
    a_ecall=0;a_ebreak=0;a_mret=0;a_illegal=0;a_uses_rs2=0;a_imm=aimm_i;
    a_is_amo=0;
    unique case (aop)
      OP_LUI:  begin a_alu_op=ALU_PASS_B;a_imm=aimm_u;a_reg_we=1; end
      OP_AUIPC:begin a_alu_op=ALU_ADD;a_use_pc=1;a_imm=aimm_u;a_reg_we=1; end
      OP_JAL:  begin a_is_jal=1;a_wb_sel=WB_PC4;a_reg_we=1;a_imm=aimm_j; end
      OP_JALR: begin a_is_jalr=1;a_wb_sel=WB_PC4;a_reg_we=1;a_imm=aimm_i; if(af3!=0)a_illegal=1; end
      OP_BRANCH: begin a_is_branch=1;a_imm=aimm_b;a_uses_rs2=1;
        unique case(af3) 3'b000:a_br_op=BR_EQ;3'b001:a_br_op=BR_NE;3'b100:a_br_op=BR_LT;
          3'b101:a_br_op=BR_GE;3'b110:a_br_op=BR_LTU;3'b111:a_br_op=BR_GEU;default:a_illegal=1; endcase end
      OP_LOAD: begin a_mem_re=1;a_reg_we=1;a_wb_sel=WB_MEM;a_imm=aimm_i;a_alu_op=ALU_ADD;
        unique case(af3) 3'b000:begin a_mw=0;a_mem_uns=0;end 3'b001:begin a_mw=1;a_mem_uns=0;end
          3'b010:begin a_mw=2;a_mem_uns=0;end 3'b100:begin a_mw=0;a_mem_uns=1;end
          3'b101:begin a_mw=1;a_mem_uns=1;end default:a_illegal=1; endcase end
      OP_STORE: begin a_mem_we=1;a_imm=aimm_s;a_alu_op=ALU_ADD;a_uses_rs2=1;
        unique case(af3) 3'b000:a_mw=0;3'b001:a_mw=1;3'b010:a_mw=2;default:a_illegal=1; endcase end
      OP_OPIMM: begin a_reg_we=1;a_imm=aimm_i;
        unique case(af3) 3'b000:a_alu_op=ALU_ADD;3'b010:a_alu_op=ALU_SLT;3'b011:a_alu_op=ALU_SLTU;
          3'b100:a_alu_op=ALU_XOR;3'b110:a_alu_op=ALU_OR;3'b111:a_alu_op=ALU_AND;
          3'b001:begin a_alu_op=ALU_SLL;if(af7!=0)a_illegal=1;a_imm={27'b0,ashamt};end
          3'b101:begin a_imm={27'b0,ashamt}; if(af7==7'b0000000)a_alu_op=ALU_SRL;
                       else if(af7==7'b0100000)a_alu_op=ALU_SRA; else a_illegal=1;end
          default:a_illegal=1; endcase end
      OP_OP: begin a_reg_we=1;a_use_imm=0;a_uses_rs2=1;
        if(af7==7'b0000001)begin a_is_md=1;a_wb_sel=WB_MD;
          unique case(af3) 3'b000:a_md_op=MD_MUL;3'b001:a_md_op=MD_MULH;3'b010:a_md_op=MD_MULHSU;
            3'b011:a_md_op=MD_MULHU;3'b100:a_md_op=MD_DIV;3'b101:a_md_op=MD_DIVU;
            3'b110:a_md_op=MD_REM;3'b111:a_md_op=MD_REMU;default:a_illegal=1; endcase
        end else begin
          unique case(af3) 3'b000:a_alu_op=alu_op_e'((af7==7'b0100000)?ALU_SUB:ALU_ADD);
            3'b001:a_alu_op=ALU_SLL;3'b010:a_alu_op=ALU_SLT;3'b011:a_alu_op=ALU_SLTU;
            3'b100:a_alu_op=ALU_XOR;3'b101:a_alu_op=alu_op_e'((af7==7'b0100000)?ALU_SRA:ALU_SRL);
            3'b110:a_alu_op=ALU_OR;3'b111:a_alu_op=ALU_AND;default:a_illegal=1; endcase
          if(af7!=7'b0000000&&!(af7==7'b0100000&&(af3==3'b000||af3==3'b101)))a_illegal=1; end end
      OP_SYSTEM: begin
        if(af3==3'b000) unique case(asys) 12'h000:a_ecall=1;12'h001:a_ebreak=1;12'h302:a_mret=1;
          12'h105:;                                     // WFI completes at once
          default:a_illegal=1; endcase
        else begin a_is_csr=1;a_reg_we=1;a_wb_sel=WB_CSR; if(af3==3'b100)a_illegal=1; end end
      OP_FENCE: if(af3>3'b001) a_illegal=1;              // FENCE, FENCE.I
      OP_AMO: begin
        // Word atomics only (funct3=010). rd<-mem (like a load): produced in W.
        // Address = rs1 (op1a, no immediate); operand = rs2 (op2a).
        a_is_amo=1; a_reg_we=1; a_uses_rs2=1; a_use_imm=0;
        if(af3!=3'b010) a_illegal=1;
      end
      default: a_illegal=1;
    endcase
  end
  // A-extension classification (word AMOs). funct5 = fx_i0[31:27].
  wire [4:0] a_amo_f5     = fx_i0[31:27];
  wire       a_is_lr      = a_is_amo && (a_amo_f5==5'b00010);   // LR.W  (rs2 must be 0)
  wire       a_is_sc      = a_is_amo && (a_amo_f5==5'b00011);   // SC.W
  wire       a_is_amo_rmw = a_is_amo && !a_is_lr && !a_is_sc;   // AMO<op>.W
  wire       a_amo_valid  = a_is_amo && (af3==3'b010) &&
      ((a_amo_f5==5'b00010 && ars2==5'd0) ||                // LR.W
       (a_amo_f5==5'b00011) || (a_amo_f5==5'b00001) ||      // SC / SWAP
       (a_amo_f5==5'b00000) || (a_amo_f5==5'b00100) ||      // ADD / XOR
       (a_amo_f5==5'b01100) || (a_amo_f5==5'b01000) ||      // AND / OR
       (a_amo_f5==5'b10000) || (a_amo_f5==5'b10100) ||      // MIN / MAX
       (a_amo_f5==5'b11000) || (a_amo_f5==5'b11100));       // MINU / MAXU

  // lane A datapath (forwarded operands)
  wire [XLEN-1:0] a_alu_a = a_use_pc?fx_pc:op1a;
  wire [XLEN-1:0] a_alu_b = a_use_imm?a_imm:op2a;
  logic [XLEN-1:0] a_alu_y; three_sipp_esr_alu u_alua(.op(a_alu_op),.a(a_alu_a),.b(a_alu_b),.y(a_alu_y));
  logic a_brtaken;
  three_sipp_esr_branch u_br_a (.br_op(a_br_op), .a(op1a), .b(op2a), .taken(a_brtaken));

  // multiply/divide (lane A only; stalls the pipeline)
  logic md_busy,md_done,md_inflight; logic [XLEN-1:0] md_result;
  three_sipp_esr_muldiv u_md(.clk(clk),.rst(rst),
    // not while W still needs its second beat: an operand may come from that load
    .start(fx_valid && a_is_md && !md_inflight && !md_busy && !mem_beat_stall),
    .op(a_md_op),.a(op1a),.b(op2a),.busy(md_busy),.done(md_done),.result(md_result));
  assign md_stall = fx_valid && a_is_md && !md_done;
  always_ff @(posedge clk) begin
    if (rst)          md_inflight <= 1'b0;
    else if (md_done) md_inflight <= 1'b0;
    else if (fx_valid && a_is_md && !md_busy && !md_inflight && !mem_beat_stall) md_inflight <= 1'b1;
  end

  // CSR (lane A)
  wire [1:0] a_csrfn=af3[1:0]; wire a_csrimm=af3[2];
  wire [XLEN-1:0] a_csrsrc=a_csrimm?{27'b0,ars1}:op1a;
  logic [XLEN-1:0] csr_rdata,a_csrwval;
  always_comb unique case(a_csrfn) 2'b01:a_csrwval=a_csrsrc;2'b10:a_csrwval=csr_rdata|a_csrsrc;
    2'b11:a_csrwval=csr_rdata&~a_csrsrc;default:a_csrwval=csr_rdata; endcase
  wire a_csr_do_write=a_is_csr && !((a_csrfn!=2'b01)&&(ars1==5'd0));

  // a valid AMO must NOT be illegal (the base decode leaves a_illegal=0 for it);
  // an AMO opcode that is not a recognized word AMO IS illegal.
  // CSRs: an address this core does not have, or a write to a read-only one, is illegal.
  // Required registers without a function here read 0 (mstatush, mimpid, mconfigptr,
  // mcountinhibit, mhpmcounter/mhpmevent 7..31).
  function automatic logic csr_exists(input logic [11:0] a);
    casez (a)      // first match wins
      12'h300, 12'h301, 12'h304, 12'h305, 12'h310, 12'h320,        // mstatus misa mie mtvec mstatush mcountinhibit
      12'h340, 12'h341, 12'h342, 12'h343, 12'h344,                 // mscratch mepc mcause mtval mip
      12'hB00, 12'hB02, 12'hB80, 12'hB82,                          // mcycle(h) minstret(h)
      12'hC00, 12'hC02, 12'hC80, 12'hC82,                          // cycle(h) instret(h)
      12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hF15: csr_exists = 1'b1;   // identification
      12'b1011_?00?_????, 12'b0011_001?_????: csr_exists = (a[4:0] >= 5'd3);   // mhpmcounter(h), mhpmevent 3..31
      default: csr_exists = 1'b0;
    endcase
  endfunction
  wire a_csr_bad = a_is_csr && (!csr_exists(asys) || (a_csr_do_write && asys[11:10] == 2'b11));
  wire a_illegal_eff = (a_illegal && !a_amo_valid) || (a_is_amo && !a_amo_valid) || a_csr_bad;
  wire a_amo_mis = a_amo_valid && (op1a[1:0] != 2'b00);            // atomics must be aligned
`ifdef RISCV_DEBUG
  // An EBREAK executed with dcsr.ebreakm set enters debug mode instead of taking
  // the normal breakpoint trap. When that fires we suppress the architectural
  // ebreak trap so the pipe drains cleanly into the halt (dpc = this ebreak's PC).
  always_comb ebreak_to_debug = fx_valid && !md_stall && !mem_beat_stall &&
                                a_ebreak && dcsr_ebreakm && !dbg_mode;
  wire a_ebreak_trap = a_ebreak && !ebreak_to_debug;
`else
  wire a_ebreak_trap = a_ebreak;
`endif
  wire a_trap = fx_valid && !md_stall && (a_illegal_eff|a_ecall|a_ebreak_trap|a_amo_mis);
  wire [3:0] a_cause=a_illegal_eff?CAUSE_ILLEGAL:a_ecall?CAUSE_ECALL_M:a_amo_mis?(a_is_lr?4'd4:4'd6):CAUSE_BREAKPOINT;
  logic [XLEN-1:0] mtvec_w,mepc_w;

  wire commitA = fx_valid && !md_stall && !mem_beat_stall;  // lane A retires next cycle

  // RV32IMAC, no interrupt inputs
  three_sipp_esr_csr #(.MISA_VAL((32'b01<<30)|(1<<12)|(1<<8)|(1<<2)|(1<<0)), .MIE_MASK(32'd0)) u_csr(.clk(clk),.rst(rst),.csr_addr(asys),.csr_rdata(csr_rdata),
    .csr_we(commitA&&a_csr_do_write&&!a_trap),.csr_wdata(a_csrwval),
    .trap_set(commitA&&a_trap),.trap_cause({1'b0,a_cause}),.trap_epc(fx_pc),.trap_tval(a_illegal_eff?fx_i0:a_amo_mis?op1a:(a_ebreak?fx_pc:32'b0)),
    .mret(commitA&&a_mret),.retire({1'b0,commitA&&!a_trap}+{1'b0,commitB}),
    .ev_branch(commitA&&a_is_branch),.ev_brtaken(commitA&&a_is_branch&&a_brtaken),
    .ev_load(commitA&&!a_trap&&(a_mem_re||(a_is_amo&&!a_is_sc))),.ev_store(commitA&&!a_trap&&(a_mem_we||(a_is_amo&&!a_is_lr))),
   .trap_interrupt(1'b0),
    .irq_timer(1'b0),.irq_soft(1'b0),.irq_ext(1'b0),.irq_req(),.irq_cause(),
    .mtvec_o(mtvec_w),.mepc_o(mepc_w));

  // lane A redirect (resolved in X) — squashes lane B and flushes the fetch.
  // With the predictor ON, control-flow ops (branch/jal/jalr) redirect ONLY on
  // a misprediction: the actual next-PC (computed here, authoritative) differs
  // from what fetch speculatively fetched next (the carried prediction). Traps
  // and MRET are never predicted, so they always redirect. This is what makes
  // the predictor a pure perf win — a correct prediction costs zero flush, a
  // wrong one is fixed exactly here, so architectural state is unchanged.
  wire [XLEN-1:0] a_jalr = (op1a+a_imm)&~32'd1;
  wire [XLEN-1:0] a_seqnext = fx_pc + {29'd0, fx_i0len};      // fall-through
  wire            a_cf_taken = a_is_jal || a_is_jalr || (a_is_branch && a_brtaken);
  // actual architectural next-PC of lane A
  logic [XLEN-1:0] a_cf_next;
  always_comb begin
    if      (a_is_jal)                 a_cf_next = fx_pc + a_imm;
    else if (a_is_jalr)                a_cf_next = a_jalr;
    else if (a_is_branch && a_brtaken) a_cf_next = fx_pc + a_imm;
    else                               a_cf_next = a_seqnext;   // not-taken / non-CF
  end
  // what fetch actually fetched next after lane A (its prediction)
  wire [XLEN-1:0] a_pred_next = fx_pred_taken ? fx_pred_target : a_seqnext;
  wire            a_is_cf     = a_is_jal || a_is_jalr || a_is_branch;
  // misprediction: fetched-next != correct-next (BPRED); else redirect on taken.
  wire            a_cf_redir  = BPRED ? (a_is_cf && (a_cf_next != a_pred_next))
                                      : a_cf_taken;

  // FENCE.I (OP_FENCE, funct3=001): flush younger fetched instructions and refetch pc+4
  wire a_fencei = (aop==OP_FENCE) && (af3==3'b001);
  wire a_redirect = commitA && (a_trap | a_mret | a_cf_redir | a_fencei);
  logic [XLEN-1:0] a_target;
  always_comb begin
    if      (a_trap) a_target = mtvec_w;
    else if (a_mret) a_target = mepc_w;
    else             a_target = a_cf_next;   // control-flow: the actual next-PC
  end
  assign redirect        = a_redirect;
  assign redirect_target = a_target;

  // ==========================================================================
  // Branch-predictor state update (gshare BHT + BTB + GHR) — driven from X.
  // JALR is predicted by the RAS (maintained at fetch) and is intentionally NOT
  // installed in the BTB, so only branch/jal update the BTB/BHT here. Indices
  // use the GHR snapshot captured when THIS branch was fetched (fx_ghist), and
  // are halfword-granular to match the F-stage lookup.
  // ==========================================================================
  wire            bp_upd_en    = commitA && !a_trap && (a_is_branch || a_is_jal);
  wire            bp_upd_cond  = a_is_branch;
  wire            bp_upd_taken = a_is_jal || (a_is_branch && a_brtaken);
  wire [XLEN-1:0] bp_upd_tgt   = fx_pc + a_imm;    // branch/jal are PC-relative
  wire [BHT_BITS-1:0] bht_wr_idx = fx_pc[BHT_BITS:1] ^ fx_ghist[BHT_BITS-1:0];
  wire [BTB_BITS-1:0] btb_wr_idx = fx_pc[BTB_BITS:1];
  wire [BTB_TAGW-1:0] btb_wr_tag = fx_pc[XLEN-1:BTB_BITS+1];
  integer bpi;
  always_ff @(posedge clk) begin
    if (rst) begin
      ghist <= '0;
      for (bpi = 0; bpi < BHT_ENTRIES; bpi = bpi + 1) bht[bpi] <= 2'b01;   // weakly N-T
      for (bpi = 0; bpi < BTB_ENTRIES; bpi = bpi + 1) btb_valid[bpi] <= 1'b0;
    end else if (BPRED && bp_upd_en) begin
      // BHT: 2-bit saturating counter toward the actual direction (cond only)
      if (bp_upd_cond) begin
        if (bp_upd_taken) bht[bht_wr_idx] <= (bht[bht_wr_idx]==2'b11) ? 2'b11 : bht[bht_wr_idx]+2'b01;
        else              bht[bht_wr_idx] <= (bht[bht_wr_idx]==2'b00) ? 2'b00 : bht[bht_wr_idx]-2'b01;
        ghist <= {ghist[GHR_BITS-2:0], bp_upd_taken};   // shift in outcome
      end
      // BTB: install/refresh the target on a TAKEN control-flow instr
      if (bp_upd_taken) begin
        btb_valid[btb_wr_idx] <= 1'b1;
        btb_tag  [btb_wr_idx] <= btb_wr_tag;
        btb_tgt  [btb_wr_idx] <= bp_upd_tgt;
        btb_isjal[btb_wr_idx] <= a_is_jal;
      end
    end
  end

  // lane A X-stage result (address for mem ops; else the wb-select value)
  logic [XLEN-1:0] a_x_result;
  always_comb unique case(a_wb_sel)
    WB_PC4 : a_x_result = fx_pc + {29'd0, fx_i0len};   // link = PC + instr length (RVC-aware)
    WB_CSR : a_x_result = csr_rdata;
    WB_MD  : a_x_result = md_result;
    default: a_x_result = a_alu_y;               // WB_ALU / WB_MEM -> alu_y (addr)
  endcase
  wire [1:0] a_off=a_alu_y[1:0];
  wire [3:0] a_be = !a_mem_we ? 4'b0000 :
                    (a_mw==2'd0)?(4'b0001<<a_off):(a_mw==2'd1)?(a_off[1]?4'b1100:4'b0011):4'b1111;
  wire [XLEN-1:0] a_store=(a_mw==2'd0)?{4{op2a[7:0]}}:(a_mw==2'd1)?{2{op2a[15:0]}}:op2a;

  // ---- lane B simple ALU ---------------------------------------------------
  wire [6:0] bop=fx_i1[6:0]; wire [2:0] bf3=fx_i1[14:12]; wire [6:0] bf7=fx_i1[31:25];
  wire b_is_op=(bop==OP_OP)&&(bf7!=7'b0000001);
  wire b_is_opimm=(bop==OP_OPIMM);
  wire b_is_lui=(bop==OP_LUI);
  wire b_is_auipc=(bop==OP_AUIPC);
  logic [XLEN-1:0] bimm_i,bimm_s,bimm_b,bimm_u,bimm_j;
  three_sipp_esr_immgen u_imm_b (.instr(fx_i1),
    .imm_i(bimm_i),.imm_s(bimm_s),.imm_b(bimm_b),.imm_u(bimm_u),.imm_j(bimm_j));
  logic [XLEN-1:0] b_imm; alu_op_e b_alu_op; logic b_use_pc,b_use_imm;
  always_comb begin
    b_alu_op=ALU_ADD;b_use_pc=0;b_use_imm=1;b_imm=bimm_i;
    if(b_is_lui) begin b_alu_op=ALU_PASS_B;b_imm=bimm_u; end
    else if(b_is_auipc) begin b_alu_op=ALU_ADD;b_use_pc=1;b_imm=bimm_u; end
    else if(b_is_opimm) begin
      unique case(bf3) 3'b000:b_alu_op=ALU_ADD;3'b010:b_alu_op=ALU_SLT;3'b011:b_alu_op=ALU_SLTU;
        3'b100:b_alu_op=ALU_XOR;3'b110:b_alu_op=ALU_OR;3'b111:b_alu_op=ALU_AND;
        3'b001:begin b_alu_op=ALU_SLL;b_imm={27'b0,bshamt};end
        3'b101:begin b_imm={27'b0,bshamt};b_alu_op=alu_op_e'((bf7==7'b0100000)?ALU_SRA:ALU_SRL);end
        default:b_alu_op=ALU_ADD; endcase
    end else if(b_is_op) begin b_use_imm=0;
      unique case(bf3) 3'b000:b_alu_op=alu_op_e'((bf7==7'b0100000)?ALU_SUB:ALU_ADD);
        3'b001:b_alu_op=ALU_SLL;3'b010:b_alu_op=ALU_SLT;3'b011:b_alu_op=ALU_SLTU;
        3'b100:b_alu_op=ALU_XOR;3'b101:b_alu_op=alu_op_e'((bf7==7'b0100000)?ALU_SRA:ALU_SRL);
        3'b110:b_alu_op=ALU_OR;3'b111:b_alu_op=ALU_AND;default:b_alu_op=ALU_ADD; endcase
    end
  end
  wire [XLEN-1:0] b_alu_a=b_use_pc?(fx_pc+32'd4):op1b;
  wire [XLEN-1:0] b_alu_b=b_use_imm?b_imm:op2b;
  logic [XLEN-1:0] b_alu_y; three_sipp_esr_alu u_alub(.op(b_alu_op),.a(b_alu_a),.b(b_alu_b),.y(b_alu_y));

  wire commitB = fx_valid && fx_pair && !md_stall && !mem_beat_stall && !a_redirect;  // squash B if A redirects

  // ==========================================================================
  // X/W pipeline register
  // ==========================================================================
  logic            xwA_valid, xwA_reg_we, xwA_mem_re, xwA_mem_we, xwA_mem_uns;
  logic [XLEN-1:0] xwA_pc, xwA_instr, xwA_result, xwA_store;
  logic [1:0]      xwA_mw, xwA_off; logic [3:0] xwA_be;
  // A-extension carried into W: type + operands (addr=rs1, b=rs2), suppressed on trap
  logic            xwA_is_amo, xwA_is_lr, xwA_is_sc, xwA_is_amo_rmw; logic [4:0] xwA_amo_f5;
  logic [XLEN-1:0] xwA_amo_addr, xwA_amo_b;
  logic            xwB_valid, xwB_reg_we;
  logic [XLEN-1:0] xwB_pc, xwB_instr, xwB_result;
`ifdef RISCV_FORMAL
  // Extra state carried to W purely for RVFI (both lanes): source reg fields +
  // read values, next-PC (pc_wdata), and lane-A trap flag. Lane B never faults,
  // never touches memory, and (paired path) is always a 32-bit op -> pc+4.
  logic [4:0]      xwA_rs1a, xwA_rs2a, xwB_rs1a, xwB_rs2a;
  logic [XLEN-1:0] xwA_rs1v, xwA_rs2v, xwB_rs1v, xwB_rs2v;
  logic [XLEN-1:0] xwA_pcw,  xwB_pcw;
  logic            xwA_trap;
`endif

  always_ff @(posedge clk) begin
    if (rst) begin xwA_valid<=1'b0; xwB_valid<=1'b0; end
    else if (mem_beat_stall) begin
      // hold the misaligned access (and its lane-B partner) in W for the 2nd beat
      xwA_valid <= xwA_valid; xwB_valid <= xwB_valid;
    end else begin
      xwA_valid   <= commitA;
      xwA_pc      <= fx_pc;      xwA_instr  <= fx_i0;
      xwA_result  <= a_x_result; xwA_rd     <= ard;
      xwA_reg_we  <= a_reg_we && !a_trap;
      xwA_mem_re  <= a_mem_re && !a_trap;
      xwA_mem_we  <= a_mem_we && !a_trap;
      xwA_mw      <= a_mw;       xwA_off    <= a_off;
      xwA_mem_uns <= a_mem_uns;  xwA_be     <= a_be;    xwA_store <= a_store;
      xwA_is_amo     <= a_is_amo && !a_trap;
      xwA_is_lr      <= a_is_lr;
      xwA_is_sc      <= a_is_sc;
      xwA_is_amo_rmw <= a_is_amo_rmw;
      xwA_amo_f5     <= a_amo_f5;
      xwA_amo_addr   <= op1a;     // rs1 = AMO address
      xwA_amo_b      <= op2a;     // rs2 = AMO operand
      xwB_valid   <= commitB;
      xwB_pc      <= fx_pc+32'd4; xwB_instr <= fx_i1;
      xwB_result  <= b_alu_y;     xwB_rd    <= brd;     xwB_reg_we <= 1'b1;
`ifdef RISCV_FORMAL
      // Lane A source fields: rs1 field always present; rs2 field only when the
      // op consumes rs2 (else report x0). Values are the forwarded operands.
      xwA_rs1a <= (aop==OP_LUI||aop==OP_AUIPC||aop==OP_JAL) ? 5'd0 : ars1;
      xwA_rs2a <= a_uses_rs2 ? ars2 : 5'd0;
      xwA_rs1v <= op1a;         xwA_rs2v <= op2a;
      // resolved next-PC: redirect target if A redirects, else PC + instr length
      // (RVC-aware: 2 for a compressed op, 4/8 handled by fallthrough length).
      // Authoritative next-PC regardless of whether a redirect fired (a correctly
      // predicted taken branch does NOT redirect but its next-PC is still the
      // target): trap/mret -> a_target, control-flow -> a_cf_next, else fall-through.
      xwA_pcw  <= (a_trap || a_mret) ? a_target : a_cf_next;
      xwA_trap <= a_trap;
      // Lane B (simple ALU): rs1 for OP/OP-IMM, rs2 only for OP; else x0.
      xwB_rs1a <= (b_is_op||b_is_opimm) ? brs1 : 5'd0;
      xwB_rs2a <= b_is_op ? brs2 : 5'd0;
      xwB_rs1v <= op1b;         xwB_rs2v <= op2b;
      xwB_pcw  <= fx_pc + 32'd8;   // A@fx_pc(+4=B), B retires -> next PC = fx_pc+8
`endif
    end
  end

  // ==========================================================================
  // W stage — lane-A memory + writeback (both lanes)
  // ==========================================================================
  // A misaligned access (word at off!=0, or half at off=3) crosses a word
  // boundary; it reads/writes two words over two cycles, freezing the pipe for
  // the extra beat via mem_beat_stall. (Within-word misaligned accesses use the
  // same unified shift path but complete in a single beat.)
  wire mem_mis = xwA_valid && (xwA_mem_re || xwA_mem_we) &&
                 ((xwA_mw==2'd2 && xwA_off!=2'b00) || (xwA_mw==2'd1 && xwA_off==2'b11));

  // ---- A-extension W-stage: LR/SC reservation + AMO<op> 2-beat RMW ----------
  // AMO addresses are word-aligned. AMO<op>.W is a read-modify-write: beat0 loads
  // the old word (frozen via mem_beat_stall, captured into ld_w0), beat2 stores
  // op(old,rs2). LR arms the reservation; SC stores rs2 only if it still matches.
  logic            resv_valid; logic [XLEN-1:0] resv_addr;
  wire             amo_here    = xwA_valid && xwA_is_amo;
  wire [XLEN-1:0]  amo_addr_al = {xwA_amo_addr[XLEN-1:2], 2'b00};
  wire             sc_ok       = resv_valid && (resv_addr == amo_addr_al);
  wire             amo_rmw_b1  = amo_here && xwA_is_amo_rmw && !beat2;  // load beat
  wire             amo_rmw_b2  = amo_here && xwA_is_amo_rmw && beat2;   // store beat
  wire             amo_do_load = amo_here && (xwA_is_lr || amo_rmw_b1);
  wire             amo_do_store= amo_here && ((xwA_is_sc && sc_ok) || amo_rmw_b2);
  logic [XLEN-1:0] amo_res;    // op(ld_w0, rs2) written back on the AMO<op> store beat
  always_comb unique case (xwA_amo_f5)
    5'b00001: amo_res = xwA_amo_b;                                            // SWAP
    5'b00000: amo_res = ld_w0 + xwA_amo_b;                                    // ADD
    5'b00100: amo_res = ld_w0 ^ xwA_amo_b;                                    // XOR
    5'b01100: amo_res = ld_w0 & xwA_amo_b;                                    // AND
    5'b01000: amo_res = ld_w0 | xwA_amo_b;                                    // OR
    5'b10000: amo_res = ($signed(ld_w0) < $signed(xwA_amo_b)) ? ld_w0 : xwA_amo_b; // MIN
    5'b10100: amo_res = ($signed(ld_w0) > $signed(xwA_amo_b)) ? ld_w0 : xwA_amo_b; // MAX
    5'b11000: amo_res = (ld_w0 < xwA_amo_b) ? ld_w0 : xwA_amo_b;              // MINU
    5'b11100: amo_res = (ld_w0 > xwA_amo_b) ? ld_w0 : xwA_amo_b;             // MAXU
    default:  amo_res = xwA_amo_b;
  endcase

  // freeze one extra cycle for a misaligned 2nd beat OR an AMO<op> load (1st) beat
  assign mem_beat_stall = (mem_mis && !beat2) || amo_rmw_b1;
  always_ff @(posedge clk) begin
    if (rst) begin beat2<=1'b0; ld_w0<=32'b0; end
    else begin
      if (mem_beat_stall) ld_w0 <= dmem_rdata;   // capture word0 (misaligned or AMO load)
      beat2 <= mem_beat_stall;
    end
  end

  // LR/SC reservation (single hart): LR arms it, SC + any plain store clear it.
  always_ff @(posedge clk) begin
    if (rst) resv_valid <= 1'b0;
    else if (amo_here && xwA_is_lr) begin resv_valid <= 1'b1; resv_addr <= amo_addr_al; end
    else if (amo_here && xwA_is_sc) resv_valid <= 1'b0;
    else if (xwA_valid && xwA_mem_we) resv_valid <= 1'b0;
  end

  // store: magnitude placed in an 8-byte window at the byte offset (low word on
  // beat0, high word on beat2). xwA_store holds the (replicated) store data.
  wire [31:0] st_raw = (xwA_mw==2'd0)?{24'b0,xwA_store[7:0]}:
                       (xwA_mw==2'd1)?{16'b0,xwA_store[15:0]}:xwA_store;
  wire [63:0] st_win = {32'b0, st_raw} << {xwA_off,3'b000};
  wire [7:0]  be_win = (((xwA_mw==2'd0)?8'h01:(xwA_mw==2'd1)?8'h03:8'h0F)) << xwA_off;

  // AMO accesses go to the word-aligned rs1 address; loads/stores use the ALU
  // result (with the misaligned +4 on beat2).
  assign dmem_addr  = amo_here ? amo_addr_al
                               : {xwA_result[XLEN-1:2],2'b00} + (beat2?32'd4:32'd0);
  assign dmem_re    = (xwA_valid && xwA_mem_re) || amo_do_load;
  assign dmem_we    = (xwA_valid && xwA_mem_we) || amo_do_store;
  assign dmem_be    = amo_here ? 4'b1111 : (beat2 ? be_win[7:4] : be_win[3:0]);
  assign dmem_wdata = amo_rmw_b2               ? amo_res      // AMO<op>: op(old,rs2)
                    : (amo_here && xwA_is_sc)  ? xwA_amo_b    // SC: store rs2
                    : (beat2 ? st_win[63:32] : st_win[31:0]);

  // load assembly: {word1,word0} >> off*8, then width-extract
  wire [63:0] ld_comb = beat2 ? {dmem_rdata, ld_w0} : {32'b0, dmem_rdata};
  wire [63:0] ld_sh   = ld_comb >> {xwA_off,3'b000};
  wire [7:0]  w_b=ld_sh[7:0]; wire [15:0] w_h=ld_sh[15:0];
  wire [XLEN-1:0] w_load=(xwA_mw==2'd0)?(xwA_mem_uns?{24'b0,w_b}:{{24{w_b[7]}},w_b}):
                         (xwA_mw==2'd1)?(xwA_mem_uns?{16'b0,w_h}:{{16{w_h[15]}},w_h}):ld_sh[31:0];

  // AMO writeback: LR -> loaded word; SC -> 0 (ok) / 1 (fail); AMO<op> -> old word
  wire [XLEN-1:0] amo_wb = xwA_is_lr ? dmem_rdata
                         : xwA_is_sc ? (sc_ok ? 32'd0 : 32'd1)
                         :             ld_w0;
  assign wA_val = amo_here    ? amo_wb
                : xwA_mem_re   ? w_load
                :                xwA_result;
  assign wA_we  = xwA_valid && xwA_reg_we && (xwA_rd!=5'd0) && !mem_beat_stall;  // commit on beat2
  assign wB_val = xwB_result;
  assign wB_we  = xwB_valid && xwB_reg_we && (xwB_rd!=5'd0) && !mem_beat_stall;

  // during a misaligned 1st beat the access has not completed — retire on beat2
  assign retA_valid=xwA_valid && !mem_beat_stall; assign retA_pc=xwA_pc; assign retA_instr=xwA_instr;
  assign retA_rd_we=wA_we; assign retA_rd=xwA_rd; assign retA_val=wA_val;
  assign retB_valid=xwB_valid && !mem_beat_stall; assign retB_pc=xwB_pc; assign retB_instr=xwB_instr;
  assign retB_rd_we=wB_we; assign retB_rd=xwB_rd; assign retB_val=wB_val;

`ifdef RISCV_DEBUG
  // ==========================================================================
  // Debug Module core support — abstract read-back + drain-to-halt controller.
  //
  // Abstract READ: while halted, a GPR read steals lane-A read port ra1a (see
  // rf_ra1a above), so the requested register value appears combinationally on
  // ard1. A local debug CSR read returns dcsr(0x7b0)/dpc(0x7b1). Abstract WRITE
  // of a GPR steals lane-A write port A (rf_gpr_we above); a debug CSR write is
  // applied in the controller below.
  //
  // HALT: dbg_haltreq (or an EBREAK with dcsr.ebreakm) freezes fetch via
  // dbg_freeze; the 1-2 instructions already in X/W drain out. Once the pipe is
  // empty (pipe_drained) the core latches dbg_mode, saves the resume PC to dpc
  // (live pc for haltreq = next-to-fetch; the ebreak's own PC for an ebreak),
  // and records dcsr.cause (3=haltreq, 1=ebreak). RESUME restores pc<=dpc and
  // clears dbg_mode (handled in the fetch always_ff via dbg_resume_now).
  // ==========================================================================
  wire pipe_drained = !fx_valid && !xwA_valid && !xwB_valid;

  // abstract read-back data (valid the cycle dbg_ar_done pulses)
  assign dbg_ar_rdata = !dbg_ar_csr             ? ard1        // GPR (rf_ra1a = regno)
                      : (dbg_ar_regno==12'h7b0) ? dcsr_val
                      : (dbg_ar_regno==12'h7b1) ? dpc
                      :                           32'd0;

  always_ff @(posedge clk) begin
    if (rst) begin
      dbg_mode<=1'b0; halt_req<=1'b0; dpc<='0; dpc_cap<='0; dpc_cap_valid<=1'b0;
      dcsr_ebreakm<=1'b0; dcsr_cause<=3'd0; dbg_ar_busy<=1'b0; dbg_ar_done<=1'b0;
    end else begin
      dbg_ar_done <= 1'b0;
      // ---- abstract command handshake (single-cycle complete) ----
      if (dbg_do) begin
        dbg_ar_busy <= 1'b1;
        dbg_ar_done <= 1'b1;
        // abstract CSR write to a local debug CSR (GPR write is done in the regfile)
        if (dbg_ar_write && dbg_ar_csr) unique case (dbg_ar_regno)
          12'h7b0: dcsr_ebreakm <= dbg_ar_wdata[15];
          12'h7b1: dpc          <= dbg_ar_wdata;
          default: ;
        endcase
      end
      if (!dbg_ar_valid) dbg_ar_busy <= 1'b0;

      // ---- halt request arming (not yet halted) ----
      if (!dbg_mode) begin
        if (dbg_haltreq) halt_req <= 1'b1;
        // an EBREAK (dcsr.ebreakm) captures its own PC as the resume point
        if (ebreak_to_debug) begin
          halt_req <= 1'b1; dpc_cap <= fx_pc; dpc_cap_valid <= 1'b1;
        end
      end
      // ---- commit the halt once the pipe has drained to a boundary ----
      if (halt_req && !dbg_mode && pipe_drained) begin
        dbg_mode      <= 1'b1;
        halt_req      <= 1'b0;
        dpc           <= dpc_cap_valid ? dpc_cap : pc;
        dcsr_cause    <= dpc_cap_valid ? 3'd1 : 3'd3;   // 1=ebreak, 3=haltreq
        dpc_cap_valid <= 1'b0;
      end
      // ---- resume ----
      if (dbg_mode && dbg_resumereq) dbg_mode <= 1'b0;
    end
  end
`endif

`ifdef RISCV_FORMAL
  // ==========================================================================
  // RVFI retirement port — two in-order channels (index 0 = lane A = older,
  // index 1 = lane B = younger). Both retire in the same cycle when a pair
  // dual-issues; lane B never retires without lane A (it is the paired junior).
  // The single monotonic order counter advances by the retire count each cycle
  // so order[A]=N, order[B]=N+1 -> the stream stays contiguous in program order.
  // ==========================================================================
  logic [63:0] rvfi_order_r;
  // number retired this cycle (0/1/2): A alone, or A+B together
  wire        rf_A_ret = retA_valid;
  wire        rf_B_ret = retB_valid;   // implies rf_A_ret (B is A's junior)
  wire [63:0] rf_next  = rvfi_order_r + (rf_A_ret ? 64'd1 : 64'd0)
                                      + (rf_B_ret ? 64'd1 : 64'd0);
  always_ff @(posedge clk) begin
    if (rst) rvfi_order_r <= 64'd0;
    else     rvfi_order_r <= rf_next;
  end

  // Lane-A memory masks (only lane A can touch memory).
  wire [3:0] rf_rmask = (xwA_mw==2'd0) ? (4'b0001 << xwA_off) :
                        (xwA_mw==2'd1) ? (xwA_off[1]?4'b1100:4'b0011) : 4'b1111;

  // ---- channel 0 = lane A ----
  assign rvfi_valid    [0] = rf_A_ret;
  assign rvfi_order    [0] = rvfi_order_r;
  assign rvfi_insn     [0] = xwA_instr;
  assign rvfi_trap     [0] = xwA_trap;
  assign rvfi_halt     [0] = 1'b0;
  assign rvfi_intr     [0] = 1'b0;
  assign rvfi_mode     [0] = 2'b11;
  assign rvfi_ixl      [0] = 2'b01;
  assign rvfi_rs1_addr [0] = xwA_rs1a;
  assign rvfi_rs2_addr [0] = xwA_rs2a;
  assign rvfi_rs1_rdata[0] = (xwA_rs1a == 5'd0) ? 32'd0 : xwA_rs1v;   // RVFI: x0 reads as 0
  assign rvfi_rs2_rdata[0] = (xwA_rs2a == 5'd0) ? 32'd0 : xwA_rs2v;   // RVFI: x0 reads as 0
  assign rvfi_rd_addr  [0] = wA_we ? xwA_rd  : 5'd0;
  assign rvfi_rd_wdata [0] = wA_we ? wA_val  : 32'd0;
  assign rvfi_pc_rdata [0] = xwA_pc;
  assign rvfi_pc_wdata [0] = xwA_pcw;
  assign rvfi_mem_addr [0] = amo_here ? amo_addr_al : {xwA_result[XLEN-1:2],2'b00};
  assign rvfi_mem_rmask[0] = (xwA_mem_re||amo_do_load)  ? rf_rmask : 4'd0;
  assign rvfi_mem_wmask[0] = (xwA_mem_we||amo_do_store) ? xwA_be   : 4'd0;
  assign rvfi_mem_rdata[0] = dmem_rdata;
  assign rvfi_mem_wdata[0] = dmem_wdata;

  // ---- channel 1 = lane B (simple ALU only: no mem, no trap, x+4 -> x+8) ----
  assign rvfi_valid    [1] = rf_B_ret;
  assign rvfi_order    [1] = rvfi_order_r + 64'd1;
  assign rvfi_insn     [1] = xwB_instr;
  assign rvfi_trap     [1] = 1'b0;
  assign rvfi_halt     [1] = 1'b0;
  assign rvfi_intr     [1] = 1'b0;
  assign rvfi_mode     [1] = 2'b11;
  assign rvfi_ixl      [1] = 2'b01;
  assign rvfi_rs1_addr [1] = xwB_rs1a;
  assign rvfi_rs2_addr [1] = xwB_rs2a;
  assign rvfi_rs1_rdata[1] = (xwB_rs1a == 5'd0) ? 32'd0 : xwB_rs1v;   // RVFI: x0 reads as 0
  assign rvfi_rs2_rdata[1] = (xwB_rs2a == 5'd0) ? 32'd0 : xwB_rs2v;   // RVFI: x0 reads as 0
  assign rvfi_rd_addr  [1] = wB_we ? xwB_rd : 5'd0;
  assign rvfi_rd_wdata [1] = wB_we ? wB_val : 32'd0;
  assign rvfi_pc_rdata [1] = xwB_pc;
  assign rvfi_pc_wdata [1] = xwB_pcw;
  assign rvfi_mem_addr [1] = 32'd0;
  assign rvfi_mem_rmask[1] = 4'd0;
  assign rvfi_mem_wmask[1] = 4'd0;
  assign rvfi_mem_rdata[1] = 32'd0;
  assign rvfi_mem_wdata[1] = 32'd0;
`endif
endmodule
