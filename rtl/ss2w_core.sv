// ============================================================================
// ss2w_core.sv - SS2W: RV32IMAC, up to two instructions per cycle, in order, five stages.
//
//   F : ss2w_fetch, two stages (F1, F2). Clocked instruction memory, two words per cycle, prediction, queue.
//   D : takes one or two instructions from the queue, reads the registers, decides where
//       each operand comes from, computes pc-relative values.
//   X : two ALUs, one address adder, one compare unit, one jump adder, multiplier inputs,
//       CSRs and traps. The data memory gets its address here. Corrections of the fetch
//       leave from a register (four lost cycles).
//   W : load data and product arrive. The register file is written one cycle later, from registers.
//
// A pair is two neighbouring instructions (A older, B younger). Either can be a load, a
// store, a branch or jump, or a multiply, with at most one of each kind in a pair and no
// load together with a multiply. B must
// not read or write the register that A writes, and a store does not follow a branch in
// the same pair. Divides, CSR and system instructions, atomics and everything that can
// trap go alone as A.
//
// Results: an ALU result is used by the next pair (wA_alu / wB_alu). A loaded value, a
// product and the results of the instructions that go alone are ready one cycle later; a
// reader directly behind them waits in D for one cycle.
// ============================================================================
`include "three_sipp_esr_pkg.sv"
`include "ss2w_pkg.sv"

module ss2w_core
  import three_sipp_esr_pkg::*;
  import ss2w_pkg::*;
#(
  parameter logic [XLEN-1:0] RESET_PC = 32'h0000_0000,
  parameter bit          RVC_PAIR  = 1'b1,   // 16-bit instructions can be paired
  parameter bit          IRQ_EN    = 1'b1,   // timer, software and external interrupt
  parameter bit          MEM_STALL = 1'b0,   // the input mem_stall is used
  parameter int unsigned BTB_BITS  = 9,
  parameter int unsigned BTB_TAG   = 6
)(
  input  logic              clk,
  input  logic              rst,
  // While mem_stall is high the core stands still and starts no access (MEM_STALL = 1).
  // A memory raises it in the cycles after an access that it cannot answer at once; the
  // data must be there in the first cycle in which mem_stall is low again. Both memories keep
  // their read data until the next read.
  input  logic              mem_stall,
  // instruction memory, clocked: data one cycle after the address
  output logic              imem_en,       // the two addresses are read in this cycle
  output logic [XLEN-1:0]   imem_addr_e,   // an even word (bit 2 = 0)
  output logic [XLEN-1:0]   imem_addr_o,   // an odd word  (bit 2 = 1)
  input  logic [XLEN-1:0]   imem_rdata_e,
  input  logic [XLEN-1:0]   imem_rdata_o,
  // data memory, clocked: read data one cycle after dmem_re, a write at the end of its cycle
  output logic [XLEN-1:0]   dmem_addr,     // word address
  output logic              dmem_re,
  output logic              dmem_we,
  output logic [3:0]        dmem_be,
  output logic [XLEN-1:0]   dmem_wdata,
  input  logic [XLEN-1:0]   dmem_rdata,
  input  logic              irq_timer,
  input  logic              irq_soft,
  input  logic              irq_ext,
  // retired instructions, A before B
  output logic              retA_valid, output logic [XLEN-1:0] retA_pc, retA_instr,
  output logic              retA_rd_we, output logic [4:0] retA_rd, output logic [XLEN-1:0] retA_val,
  output logic              retB_valid, output logic [XLEN-1:0] retB_pc, retB_instr,
  output logic              retB_rd_we, output logic [4:0] retB_rd, output logic [XLEN-1:0] retB_val
`ifdef RISCV_DEBUG
  ,
  input  logic              dbg_haltreq,
  input  logic              dbg_resumereq,
  output logic              dbg_halted,
  input  logic              dbg_ar_valid,
  input  logic              dbg_ar_write,
  input  logic              dbg_ar_csr,
  input  logic [11:0]       dbg_ar_regno,
  input  logic [XLEN-1:0]   dbg_ar_wdata,
  output logic [XLEN-1:0]   dbg_ar_rdata,
  output logic              dbg_ar_done
`endif
`ifdef RISCV_FORMAL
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
  localparam logic [6:0] OP_AMO = 7'b0101111;
  // A load or store over a word boundary does its second word in the cycle after it left X.
  // The whole core stands still in that cycle (b2_q), so that no other decision has to wait
  // for the address of the access.
  logic b2_q, b2_load;
  wire ce_ext = !(MEM_STALL && mem_stall);
  wire ce     = ce_ext && !b2_q;
  assign imem_en = ce;

  // ==========================================================================
  // Decode of one instruction
  // ==========================================================================
  typedef struct packed {
    logic alu;                  // OP, OP-IMM
    logic passb;                // LUI, JAL, JALR: the result is operand b
    logic lui, auipc, jal, jalr, br, load, store, mul, div;
    logic ser;                  // goes alone: CSR, system, FENCE, atomics, illegal
    logic csr, ecall, ebreak, mret, fencei, amo, ill;
    logic use1, use2, wr, alt;
  } dec_t;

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

  // What selects data (use*, passb, alt, auipc, wr) looks at the opcode only: an instruction
  // that turns out to be illegal traps, and nothing it selected is used.
  function automatic dec_t dec(input logic [31:0] i);
    logic [6:0] op; logic [2:0] f3; logic [6:0] f7; logic [4:0] f5;
    logic o_lui, o_auipc, o_jal, o_jalr, o_br, o_ld, o_st, o_imm, o_op, o_sys, o_fence, o_amo, f7z, f7s, known, sys_ok, amo_ok, sys0;
    op = i[6:0]; f3 = i[14:12]; f7 = i[31:25]; f5 = i[31:27];
    o_lui = (op == OP_LUI);      o_auipc = (op == OP_AUIPC); o_jal = (op == OP_JAL);     o_jalr = (op == OP_JALR);
    o_br  = (op == OP_BRANCH);   o_ld = (op == OP_LOAD);     o_st = (op == OP_STORE);    o_imm = (op == OP_OPIMM);
    o_op  = (op == OP_OP);       o_sys = (op == OP_SYSTEM);  o_fence = (op == OP_FENCE); o_amo = (op == OP_AMO);
    f7z = (f7 == 7'd0); f7s = (f7 == 7'b0100000);
    dec = '0;
    dec.lui   = o_lui;  dec.auipc = o_auipc;  dec.jal = o_jal;
    dec.jalr  = o_jalr && (f3 == 3'b000);
    dec.br    = o_br && (f3[2:1] != 2'b01);
    dec.load  = o_ld && (f3 != 3'b011) && (f3 < 3'b110);
    dec.store = o_st && (f3 < 3'b011);
    dec.mul   = o_op && (f7 == 7'b0000001) && !f3[2];
    dec.div   = o_op && (f7 == 7'b0000001) &&  f3[2];
    dec.alu   = (o_imm && ((f3[1:0] != 2'b01) || f7z || (f7s && f3[2]))) ||
                (o_op  && (f7z || (f7s && (f3 == 3'b000 || f3 == 3'b101))));
    known     = o_lui || o_auipc || o_jal || dec.jalr || dec.br || dec.load || dec.store || dec.mul || dec.div || dec.alu;
    dec.ser   = !known;
    // system and atomic instructions
    dec.csr    = o_sys && (f3 != 3'b000);
    sys0       = o_sys && (i[19:7] == 13'd0);          // rs1, funct3 and rd must be 0
    dec.ecall  = sys0 && (i[31:20] == 12'h000);
    dec.ebreak = sys0 && (i[31:20] == 12'h001);
    dec.mret   = sys0 && (i[31:20] == 12'h302);
    // an access to a CSR that does not exist, or a write to a read-only one, is illegal; WFI (105) completes at once
    sys_ok = o_sys && ((f3 == 3'b000) ? (dec.ecall || dec.ebreak || dec.mret || (sys0 && i[31:20] == 12'h105))
                     : ((f3 != 3'b100) && csr_exists(i[31:20]) && !((f3[1:0] == 2'b01 || i[19:15] != 5'd0) && i[31:30] == 2'b11)));
    amo_ok = o_amo && (f3 == 3'b010) &&
             ((f5 == 5'b00010 && i[24:20] == 5'd0) ||                      // LR.W
              (f5 == 5'b00011) || (f5 == 5'b00001) ||                      // SC, SWAP
              (f5 == 5'b00000) || (f5 == 5'b00100) ||                      // ADD, XOR
              (f5 == 5'b01100) || (f5 == 5'b01000) ||                      // AND, OR
              (f5 == 5'b10000) || (f5 == 5'b10100) ||                      // MIN, MAX
              (f5 == 5'b11000) || (f5 == 5'b11100));                       // MINU, MAXU
    dec.amo    = amo_ok;
    dec.fencei = o_fence && (f3 == 3'b001);
    dec.ill    = !known && !sys_ok && !amo_ok && !(o_fence && (f3 <= 3'b001));
    // data selection
    dec.passb = o_lui || o_jal || o_jalr;
    dec.use1  = o_jalr || o_br || o_ld || o_st || o_imm || o_op || o_amo || (o_sys && !f3[2] && f3 != 3'b000);
    dec.use2  = o_br || o_st || o_op || (o_amo && f5 != 5'b00010);
    dec.wr    = (o_lui || o_auipc || o_jal || o_jalr || o_ld || o_imm || o_op || o_amo || dec.csr) && (i[11:7] != 5'd0);
    dec.alt   = f7[5] && (o_op || (o_imm && f3 == 3'b101));
  endfunction
  // operand b of an instruction that does not use rs2, and the ALU function, from opcode bits
  function automatic logic is_link(input logic [31:0] i);  is_link  = i[6] && i[2]; endfunction           // JAL, JALR
  function automatic logic is_upper(input logic [31:0] i); is_upper = i[4] && i[2]; endfunction           // LUI, AUIPC
  function automatic logic is_arith(input logic [31:0] i); is_arith = i[4] && !i[2]; endfunction          // OP, OP-IMM

  function automatic logic [4:0] alu_u(input logic arith, input logic [2:0] f3, input logic alt);
    logic [2:0] f; f = arith ? f3 : 3'b000;
    alu_u = {!f[2], (f[2:1] == 2'b01) || alt, f[2] && f[1:0] != 2'b01, f[1:0] == 2'b01, f == 3'b000};
  endfunction

  // operand in X: register, result of A or B of the pair before, or late_q
  function automatic logic [31:0] mux4(input logic [1:0] s, input logic [31:0] op, wa, wb, lt);
    unique case (s)
      2'd0: mux4 = op;
      2'd1: mux4 = wa;
      2'd2: mux4 = wb;
      default: mux4 = lt;
    endcase
  endfunction

  // ==========================================================================
  // F
  // ==========================================================================
  logic        rdr_q;
  logic [31:1] rdr_tgt_q;
  logic        q0v, q1v;
  qent_t       q0, q1;
  logic [1:0]  pop;
  logic [31:1] f_pc;
  logic        t_en, t_comp, t_call, t_cond, t_taken;
  logic [31:1] t_pc, t_tgt;
  logic [1:0]  t_type, t_ctr;
  logic [BHTW-1:0] t_bidx;
  logic        x_push, x_pop;
  logic [31:1] x_seq;

  ss2w_fetch #(.RESET_PC(RESET_PC), .RVC_PAIR(RVC_PAIR), .BTB_BITS(BTB_BITS), .BTB_TAG(BTB_TAG)) u_fetch (
    .clk, .rst, .ce, .imem_addr_e, .imem_addr_o, .imem_rdata_e, .imem_rdata_o,
    .rdr(rdr_q), .rdr_tgt(rdr_tgt_q), .q0_valid(q0v), .q1_valid(q1v), .q0, .q1, .pop, .f_pc,
    .t_en, .t_pc, .t_comp, .t_type, .t_call, .t_cond, .t_taken, .t_tgt, .t_bidx, .t_ctr,
    .x_push, .x_pop, .x_link);

  // ==========================================================================
  // Pipeline registers
  // ==========================================================================
  // X: the pair that executes
  // The pair that entered X while a wrong fetch was found is taken back one cycle later, when
  // the correction leaves its register (rdr_q): nothing in D has to wait for the branch.
  logic            xA_v_q, xB_v_q, x_mem_q;
  wire             xA_valid = xA_v_q && !rdr_q, xB_valid = xB_v_q && !rdr_q;
  logic [31:1]     xA_pc, xB_pc;
  logic [31:0]     xA_instr, xB_instr;
  logic            xA_comp, xB_comp;
  logic [4:0]      xA_rd, xB_rd;
  logic            xA_we, xB_we;            // writes a register (not x0)
  logic            xA_late, xB_late;        // the result comes in W
  logic [2:0]      xA_aop, xB_aop;          // ALU function
  logic            xA_alt, xB_alt;
  logic [4:0]      xA_u, xB_u;              // {left, sub, logic, shift, add}, decoded ALU function
  logic [31:0]     opA_a, opA_b, opB_a, opB_b;
  logic [1:0]      selA_a, selA_b, selB_a, selB_b;       // 0 register, 1 wA_alu, 2 wB_alu, 3 late_q
  // Units that either instruction can use have their own operand registers: the choice
  // between A and B is made in D.
  logic [31:0]     u_agu, u_sd, u_ca, u_cb, u_ma, u_mb;
  wire             x_mem = x_mem_q && !rdr_q;
  logic            x_mem_lane, x_load, x_store, x_uns;
  logic [1:0]      x_mw, sel_agu, sel_sd;
  logic [31:0]     x_agu_imm;
  logic            x_cf, x_cf_lane, x_cf_br, x_cf_jal, x_cf_jalr, x_ptaken, x_smis, x_call, x_ret;
  logic [2:0]      x_cf_f3;
  logic [31:1]     x_ptgt, x_tgt;
  logic [BHTW-1:0] x_bidx;
  logic [1:0]      x_ctr, sel_ca, sel_cb;
  logic [31:0]     x_jimm;
  logic            x_mul, x_mul_lane;
  logic [1:0]      x_mul_f3, sel_ma, sel_mb;
  logic            x_ser, x_csr, x_ecall, x_ebreak, x_mret, x_ill, x_amo, x_int, x_div;
  logic [3:0]      x_int_cause;
  // W: the pair whose results are written
  // B behind a branch that was predicted wrong: the correction in rdr_q cancels it in W
  logic            wA_valid, wB_v_q, wA_we, wB_we_q, wA_trap, w_cf_a;
  wire             w_kill = rdr_q && w_cf_a;
  wire             wB_valid = wB_v_q && !w_kill, wB_we = wB_we_q && !w_kill;
  logic [4:0]      wA_rd, wB_rd;
  logic [31:0]     wA_alu, wB_alu, wA_res, wB_res;
  logic [31:1]     wA_pc, wB_pc;
  logic [31:0]     wA_instr, wB_instr;
  logic [1:0]      wA_rsel, wB_rsel;        // 0 ALU, 1 load, 2 product, 3 w_spec_val
  logic [31:0]     w_spec_val;
  logic            wA_late, wB_late;        // a loaded value or a product
  // behind W: what is written to the register file, and the late result of the pair
  logic            qA_we, qB_we;
  logic [4:0]      qA_rd, qB_rd;
  logic            qA_late, qB_late;        // the value is in late_q
  logic [31:0]     qA_res, qB_res, late_q;
  logic            w_uns, w_two, w_mul_hi;
  logic [1:0]      w_mw, w_off, w_slane;      // w_slane: byte of the word that holds the sign

  logic            x_wait, rdr_d, kill_b;
  logic            dbg_freeze, dbg_mode, dbg_resume_now;
  logic [31:1]     dpc;

  // ==========================================================================
  // D : decode, operands, pairing
  // ==========================================================================
  logic        irq_req;
  logic [3:0]  irq_cause;
  // The CSRs change one cycle after an instruction left X (see q_*). So a CSR or system
  // instruction and an interrupt enter X only when it is empty, and nothing follows one of
  // them for two cycles: each sees every earlier change, and nothing later sees old state.
  logic        ser_q;
  wire         irq_pend = IRQ_EN && irq_req;
  wire         blk      = x_wait || (xA_v_q && x_ser) || ser_q || dbg_freeze || rdr_q;
  wire         take_irq = irq_pend && q0v && !blk && !xA_v_q;

  dec_t dA, dB;
  assign dA     = dec(q0.instr);
  assign dB     = dec(q1.instr);

  wire [4:0] rs1A = q0.instr[19:15], rs2A = q0.instr[24:20], rdA = q0.instr[11:7];
  wire [4:0] rs1B = q1.instr[19:15], rs2B = q1.instr[24:20], rdB = q1.instr[11:7];

  wire [31:0]  qA_val = qA_late ? late_q : qA_res;
  wire [31:0]  qB_val = qB_late ? late_q : qB_res;
  logic [4:0]  rf_ra [0:3];
  logic [31:0] rf_rd [0:3];
  logic        rf_wea;
  logic [4:0]  rf_waa;
  logic [31:0] rf_wda;
`ifdef RISCV_DEBUG
  logic        dbg_ar_busy;
  wire         dbg_do     = dbg_mode && dbg_ar_valid && !dbg_ar_busy;
  wire         dbg_gpr_we = dbg_do && dbg_ar_write && !dbg_ar_csr && (dbg_ar_regno[4:0] != 5'd0);
  // while halted the debugger uses read port 0 and write port A; the pipeline is empty
  assign rf_ra[0] = (dbg_mode && dbg_ar_valid && !dbg_ar_csr) ? dbg_ar_regno[4:0] : rs1A;
  assign rf_wea   = ce && (dbg_gpr_we | qA_we);
  assign rf_waa   = dbg_gpr_we ? dbg_ar_regno[4:0] : qA_rd;
  assign rf_wda   = dbg_gpr_we ? dbg_ar_wdata : qA_val;
`else
  assign rf_ra[0] = rs1A;
  assign rf_wea   = ce && qA_we;
  assign rf_waa   = qA_rd;
  assign rf_wda   = qA_val;
`endif
  assign rf_ra[1] = rs2A;
  assign rf_ra[2] = rs1B;
  assign rf_ra[3] = rs2B;
  ss2w_regfile u_rf (.clk, .ra(rf_ra), .rd(rf_rd), .wea(rf_wea), .web(ce && qB_we), .waa(rf_waa), .wab(qB_rd),
                     .wda(rf_wda), .wdb(qB_val));

  // Where does each of the four register operands come from? The newest writer counts.
  //   pair in X    : from wA_alu / wB_alu in the next cycle, or wait if the result is late
  //   pair in W    : its ALU result now, or late_q in the next cycle
  //   pair behind W: qA_val / qB_val now, while it is written
  //   otherwise    : the register file
  wire [3:0] d_use = {dB.use2, dB.use1, dA.use2, dA.use1};
  wire [31:0] wA_early = (wA_rsel == 2'd3) ? w_spec_val : wA_alu;
  logic [3:0]  d_haz;
  logic [1:0]  d_xs  [0:3];
  logic [31:0] d_val [0:3];
  always_comb for (int k = 0; k < 4; k++) begin
    logic mxa, mxb, mwa, mwb, mqa, mqb;
    mxb = xB_we && (xB_rd == rf_ra[k]);
    mxa = xA_we && (xA_rd == rf_ra[k]);
    mwb = wB_we && (wB_rd == rf_ra[k]);
    mwa = wA_we && (wA_rd == rf_ra[k]);
    mqb = qB_we && (qB_rd == rf_ra[k]);
    mqa = qA_we && (qA_rd == rf_ra[k]);
    d_haz[k] = d_use[k] && (mxb ? xB_late : (mxa && xA_late));
    d_xs[k]  = !d_use[k] ? 2'd0 : mxb ? 2'd2 : mxa ? 2'd1 : mwb ? {2{wB_late}} : {2{mwa && wA_late}};
    d_val[k] = mwb ? wB_alu : mwa ? wA_early : mqb ? qB_val : mqa ? qA_val : rf_rd[k];
  end

  // pc-relative values
  function automatic logic [31:0] imm_i(input logic [31:0] i); imm_i = {{20{i[31]}}, i[31:20]}; endfunction
  function automatic logic [31:0] imm_s(input logic [31:0] i); imm_s = {{20{i[31]}}, i[31:25], i[11:7]}; endfunction
  function automatic logic [31:0] imm_b(input logic [31:0] i); imm_b = {{19{i[31]}}, i[31], i[7], i[30:25], i[11:8], 1'b0}; endfunction
  function automatic logic [31:0] imm_u(input logic [31:0] i); imm_u = {i[31:12], 12'b0}; endfunction
  function automatic logic [31:0] imm_j(input logic [31:0] i); imm_j = {{11{i[31]}}, i[31], i[19:12], i[20], i[30:21], 1'b0}; endfunction

  // target of a branch or JAL; opcode bit 3 tells them apart. keep: both sums are complete
  // before the late choice between A and B
  (* keep = "true" *) wire [31:0] pcimmA = {q0.pc, 1'b0} + (q0.instr[3] ? imm_j(q0.instr) : imm_b(q0.instr));
  (* keep = "true" *) wire [31:0] pcimmB = {q1.pc, 1'b0} + (q1.instr[3] ? imm_j(q1.instr) : imm_b(q1.instr));
  (* keep = "true" *) wire [31:0] seqA   = {q0.pc, 1'b0} + (q0.comp ? 32'd2 : 32'd4);
  (* keep = "true" *) wire [31:0] seqB   = {q1.pc, 1'b0} + (q1.comp ? 32'd2 : 32'd4);
  wire [31:0] bvalA  = is_link(q0.instr) ? seqA : is_upper(q0.instr) ? imm_u(q0.instr) : imm_i(q0.instr);
  wire [31:0] bvalB  = is_link(q1.instr) ? seqB : is_upper(q1.instr) ? imm_u(q1.instr) : imm_i(q1.instr);

  // pairing
  wire cfA   = dA.br || dA.jal || dA.jalr;
  wire cfB   = dB.br || dB.jal || dB.jalr;
  wire rcapA = cfA || q0.ptaken || dA.fencei;          // fetch may have to be corrected after it
  wire rcapB = cfB || q1.ptaken;
  wire memA  = dA.load || dA.store;
  wire memB  = dB.load || dB.store;
  wire rawAB = dA.wr && ((dB.use1 && rs1B == rdA) || (dB.use2 && rs2B == rdA));
  wire wawAB = dA.wr && dB.wr && (rdA == rdB);
  wire pairok = q1v && !irq_pend && !dA.ser && !dA.div && !dB.ser && !dB.div &&
                !(rcapA && rcapB) && !(memA && memB) && !((dA.load || dA.mul) && dB.mul) && !(dA.mul && dB.load) && !(rcapA && dB.store) &&
                !rawAB && !wawAB && !(d_haz[2] || d_haz[3]);
  wire ser_wait = (dA.ser || irq_pend) && xA_v_q;
  wire issA = q0v && !blk && !ser_wait && (take_irq || !(d_haz[0] || d_haz[1]));
  wire issB = issA && pairok;
  assign pop = {issB, issA && !issB};

  // ==========================================================================
  // X : operands and units
  // ==========================================================================
  wire [31:0] xa_A = mux4(selA_a, opA_a, wA_alu, wB_alu, late_q);
  wire [31:0] xb_A = mux4(selA_b, opA_b, wA_alu, wB_alu, late_q);
  wire [31:0] xa_B = mux4(selB_a, opB_a, wA_alu, wB_alu, late_q);
  wire [31:0] xb_B = mux4(selB_b, opB_b, wA_alu, wB_alu, late_q);
  logic [31:0] yA, yB;
  ss2w_alu u_alu_a (.op(xA_aop), .alt(xA_alt), .u_add(xA_u[0]), .u_sh(xA_u[1]), .u_lg(xA_u[2]), .sub(xA_u[3]), .left(xA_u[4]),
                    .a(xa_A), .b(xb_A), .y(yA));
  ss2w_alu u_alu_b (.op(xB_aop), .alt(xB_alt), .u_add(xB_u[0]), .u_sh(xB_u[1]), .u_lg(xB_u[2]), .sub(xB_u[3]), .left(xB_u[4]),
                    .a(xa_B), .b(xb_B), .y(yB));

  // address of a load, a store or an atomic
  wire [31:0] agu_base = mux4(sel_agu, u_agu, wA_alu, wB_alu, late_q);
  wire [31:0] agu      = agu_base + x_agu_imm;
  wire [1:0]  off      = agu[1:0];
  wire [31:0] sd       = mux4(sel_sd, u_sd, wA_alu, wB_alu, late_q);
  // branch and JALR
  wire [31:0] ca = mux4(sel_ca, u_ca, wA_alu, wB_alu, late_q);
  wire [31:0] cb = mux4(sel_cb, u_cb, wA_alu, wB_alu, late_q);
  wire [31:0] jsum = ca + x_jimm;
  wire cmp_eq  = (ca == cb);
  wire cmp_lt  = ({ca[31] ^ !x_cf_f3[1], ca[30:0]} < {cb[31] ^ !x_cf_f3[1], cb[30:0]});   // f3[1]: unsigned
  wire br_tk   = (x_cf_f3[2] ? cmp_lt : cmp_eq) ^ x_cf_f3[0];
  // multiplier operands
  wire [31:0] ma = mux4(sel_ma, u_ma, wA_alu, wB_alu, late_q);
  wire [31:0] mb = mux4(sel_mb, u_mb, wA_alu, wB_alu, late_q);

  // ---- control transfer: was the fetch right? -------------------------------
  wire        cf_taken = x_cf_br ? br_tk : (x_cf_jal || x_cf_jalr);
  wire        x_tgt_ok = (x_ptgt == x_tgt);
  wire        cf_mis   = x_smis || (x_cf_jal && !(x_ptaken && x_tgt_ok)) ||
                         (x_cf_br   && (br_tk ? !(x_ptaken && x_tgt_ok) : x_ptaken)) ||
                         (x_cf_jalr && !(x_ptaken && x_ptgt == jsum[31:1]));
  wire [31:1] cf_next  = x_cf_br   ? (br_tk ? x_tgt : x_seq) :
                         x_cf_jalr ? jsum[31:1] :
                         x_cf_jal  ? x_tgt : x_seq;
  wire        cf_redir = x_cf && cf_mis;
  assign kill_b = xB_valid && cf_redir && !x_cf_lane;

  // ---- instructions that go alone (lane A) --------------------------------------
  wire [4:0] x_f5   = xA_instr[31:27];
  logic      x_lr, x_sc, x_rmw;
  // Every atomic stays at least two cycles. The first one finds out about a misaligned
  // address and compares the reservation; later cycles use the registers.
  logic        amo_mis_q;
  wire         amo_mis = x_amo && amo_mis_q;
  logic [1:0]  amo_ph;
  logic [31:0] amo_old;
  logic        resv_valid;
  logic [31:2] resv_addr;
  logic        sc_ok;
  logic [31:0] amo_res;
  wire [31:0] amo_b = opA_b;                 // rs2; complete in its register from the second cycle on
  always_comb unique case (x_f5)
    5'b00001: amo_res = amo_b;                                                  // SWAP
    5'b00000: amo_res = amo_old + amo_b;
    5'b00100: amo_res = amo_old ^ amo_b;
    5'b01100: amo_res = amo_old & amo_b;
    5'b01000: amo_res = amo_old | amo_b;
    5'b10000: amo_res = ($signed(amo_old) < $signed(amo_b)) ? amo_old : amo_b;   // MIN
    5'b10100: amo_res = ($signed(amo_old) > $signed(amo_b)) ? amo_old : amo_b;   // MAX
    5'b11000: amo_res = (amo_old < amo_b) ? amo_old : amo_b;                     // MINU
    5'b11100: amo_res = (amo_old > amo_b) ? amo_old : amo_b;                     // MAXU
    default:  amo_res = amo_b;
  endcase
  wire amo_wait = x_amo && ((amo_ph == 2'd0) || (x_rmw && !amo_mis_q && amo_ph == 2'd1));
  wire amo_re   = xA_valid && x_amo && !x_sc && (amo_ph == 2'd0) && (off == 2'b00);
  wire amo_we   = xA_valid && x_amo && !amo_mis_q && ((x_sc && sc_ok && amo_ph == 2'd1) || (x_rmw && amo_ph == 2'd2));

  // divide
  logic        div_busy, div_done, div_run;
  logic [31:0] div_result;
  wire         div_start = xA_valid && x_div && !div_run;
  ss2w_div u_div (.clk, .rst, .ce, .start(div_start), .is_signed(!xA_instr[12]), .is_rem(xA_instr[13]),
                  .a(xa_A), .b(xb_A), .busy(div_busy), .done(div_done), .result(div_result));
  always_ff @(posedge clk) if (rst) div_run <= 1'b0; else if (ce) div_run <= (div_run || div_start) && !div_done;

  // a load or store that crosses a word boundary: second word in the next cycle, see b2_q
  wire xing = x_mem && ((x_mw == 2'd2 && off != 2'b00) || (x_mw == 2'd1 && off == 2'b11));
  assign x_wait = xA_valid && ((x_div && !div_done) || amo_wait);

  // ---- traps ------------------------------------------------------------------
`ifdef RISCV_DEBUG
  logic      dcsr_ebreakm;
  wire       to_debug = x_ser && x_ebreak && !x_int && dcsr_ebreakm && !dbg_mode;
`else
  wire       to_debug = 1'b0;
`endif
  wire       commitA  = xA_valid && !x_wait;
  wire       x_trapc  = x_ser && (x_ill || x_ecall || (x_ebreak && !to_debug) || amo_mis || x_int);
  wire       x_trap   = commitA && x_trapc;
  wire       commitB  = xB_valid && commitA;              // w_kill can still cancel it
  wire       retA     = commitA && !x_trapc && !to_debug;       // A has executed
  wire [3:0] x_cause  = x_int ? x_int_cause : x_ill ? CAUSE_ILLEGAL : x_ecall ? CAUSE_ECALL_M :
                        amo_mis ? (x_lr ? 4'd4 : 4'd6) : CAUSE_BREAKPOINT;
  wire [31:0] x_tval  = x_int ? 32'd0 : x_ill ? xA_instr : x_ecall ? 32'd0 : amo_mis ? agu : {xA_pc, 1'b0};

  // ---- CSRs ---------------------------------------------------------------------
  wire [1:0]  csr_fn  = xA_instr[13:12];
  wire [31:0] csr_src = xA_instr[14] ? {27'b0, xA_instr[19:15]} : xa_A;
  logic [31:0] csr_rdata, csr_wval, mtvec_w, mepc_w;
  always_comb unique case (csr_fn)
    2'b01:   csr_wval = csr_src;
    2'b10:   csr_wval = csr_rdata | csr_src;
    2'b11:   csr_wval = csr_rdata & ~csr_src;
    default: csr_wval = csr_rdata;
  endcase
  wire csr_wr = x_csr && !((csr_fn != 2'b01) && (xA_instr[19:15] == 5'd0));
  wire x_cf_done = commitA && x_cf && !x_trapc && !to_debug && (!x_cf_lane || commitB);
  // What changes the CSRs leaves X through registers and takes effect one cycle later.
  logic        q_csr_we, q_trap, q_mret, q_int, q_evb, q_evt, q_evl, q_evlb, q_evs, q_retA, q_retB;
  logic [31:0] q_csr_wdata, q_tval;
  logic [31:1] q_epc;
  logic [3:0]  q_cause;
  always_ff @(posedge clk) begin
    if (rst) begin
      q_csr_we <= 1'b0; q_trap <= 1'b0; q_mret <= 1'b0; q_retA <= 1'b0; q_retB <= 1'b0; ser_q <= 1'b0;
      q_evb <= 1'b0; q_evt <= 1'b0; q_evl <= 1'b0; q_evlb <= 1'b0; q_evs <= 1'b0;
    end else if (ce) begin
      q_csr_we <= retA && csr_wr;
      q_trap   <= x_trap;
      q_mret   <= retA && x_ser && x_mret;
      q_retA   <= retA;
      q_retB   <= commitB;
      ser_q    <= commitA && x_ser;
      q_evb    <= x_cf_done && x_cf_br;
      q_evt    <= x_cf_done && x_cf_br && br_tk;
      q_evl    <= (x_mem && x_load && !x_mem_lane && retA) || (retA && x_amo && !x_sc);
      q_evlb   <= x_mem && x_load && x_mem_lane && commitB;
      q_evs    <= (x_mem && x_store && commitA) || (retA && x_amo && !x_lr);
    end
    if (ce) begin
      q_csr_wdata <= csr_wval;
      q_cause <= x_cause; q_int <= x_int; q_epc <= xA_pc; q_tval <= x_tval;
    end
  end
  // One address register for reading in X and writing one cycle later: nothing follows a CSR
  // instruction for two cycles, so it can keep the address that long.
  logic [11:0] csr_a_q;
  always_ff @(posedge clk) if (ce && !(xA_v_q && x_ser)) csr_a_q <= q0.instr[31:20];
  three_sipp_esr_csr #(.MISA_VAL((32'b01 << 30) | (1 << 12) | (1 << 8) | (1 << 2) | (1 << 0)),
                       .MIE_MASK(IRQ_EN ? 32'h0000_0888 : 32'd0)) u_csr (
    .clk, .rst, .csr_addr(csr_a_q), .csr_rdata,
    .csr_we(ce && q_csr_we), .csr_wdata(q_csr_wdata),
    .priv_o(), .fetch_m_o(), .data_m_o(), .mmwp_o(), .mml_o(), .pmpcfg_o(), .pmpaddr_o(),
    .trap_set(ce && q_trap), .trap_cause({1'b0, q_cause}), .trap_interrupt(q_int),
    .trap_epc({q_epc, 1'b0}), .trap_tval(q_tval),
    .mret(ce && q_mret), .retire(ce ? {1'b0, q_retA} + {1'b0, q_retB && !w_kill} : 2'd0),
    .ev_branch(ce && q_evb), .ev_brtaken(ce && q_evt), .ev_load(ce && (q_evl || (q_evlb && !w_kill))), .ev_store(ce && q_evs),
    .irq_timer(IRQ_EN && irq_timer), .irq_soft(IRQ_EN && irq_soft), .irq_ext(IRQ_EN && irq_ext),
    .tw_o(), .mtvec_o(mtvec_w), .mepc_o(mepc_w), .irq_req, .irq_cause);

  // ---- correction of the fetch, from a register ---------------------------------------
  assign rdr_d = commitA && (x_trapc || (x_ser && x_mret) || cf_redir) && !to_debug;
  always_ff @(posedge clk) begin
    if (rst) begin
      rdr_q <= 1'b1; rdr_tgt_q <= RESET_PC[31:1];
    end else if (ce) begin
      rdr_q     <= rdr_d || dbg_resume_now;
      rdr_tgt_q <= dbg_resume_now ? dpc : x_trapc ? mtvec_w[31:1] : (x_ser && x_mret) ? mepc_w[31:1] : cf_next;
    end
  end

  // predictor training, one cycle after the instruction left X
  wire x_phantom = !(x_cf_br || x_cf_jal || x_cf_jalr);
  always_ff @(posedge clk) if (rst) t_en <= 1'b0; else if (ce) begin
    t_en    <= x_cf_done && (!x_phantom || x_ptaken);
    t_pc    <= x_cf_lane ? xB_pc : xA_pc;
    t_comp  <= x_cf_lane ? xB_comp : xA_comp;
    t_type  <= x_cf_br ? BT_BRANCH : (x_cf_jalr && x_ret) ? BT_RET : (x_cf_jal || x_cf_jalr) ? BT_JUMP : BT_NONE;
    t_call  <= x_call;
    t_cond  <= x_cf_br;
    t_taken <= cf_taken;
    t_tgt   <= x_cf_jalr ? jsum[31:1] : x_tgt;           // used only when it was taken
    t_bidx  <= x_bidx;
    t_ctr   <= x_ctr;
  end
  logic [31:1] x_link;
  always_ff @(posedge clk) if (rst) begin x_push <= 1'b0; x_pop <= 1'b0; end else if (ce) begin
    x_push <= x_cf_done && x_call;
    x_pop  <= x_cf_done && x_ret;
    x_link <= x_seq;
  end

  // ---- data memory -----------------------------------------------------------------
  // the data is only rotated: both words of a crossing store use the same value, and bytes
  // without their enable carry no meaning
  logic [31:0] st_rot;
  always_comb unique case (off)
    2'd0:    st_rot = sd;
    2'd1:    st_rot = {sd[23:0], sd[31:24]};
    2'd2:    st_rot = {sd[15:0], sd[31:16]};
    default: st_rot = {sd[7:0],  sd[31:8]};
  endcase
  wire [7:0]  be_win = ((x_mw == 2'd0) ? 8'h01 : (x_mw == 2'd1) ? 8'h03 : 8'h0F) << off;
  logic        b2_store, b2_lane;
  logic [31:2] b2_word;
  logic [3:0]  b2_be;
  logic [31:0] b2_wdata;
  always_ff @(posedge clk) begin
    if (rst) b2_q <= 1'b0;
    else if (ce_ext) b2_q <= !b2_q && xing;           // also for a load that w_kill cancels
    if (ce) begin
      b2_load <= x_load;  b2_store <= x_store;  b2_word <= agu[31:2];
      b2_be   <= be_win[7:4];  b2_wdata <= st_rot;  b2_lane <= x_mem_lane;
    end
  end
  wire [31:2] b2_next = b2_word + 30'd1;
  assign dmem_addr  = {b2_q ? b2_next : agu[31:2], 2'b00};
  assign dmem_re    = ce_ext && (b2_q ? (b2_load && !(b2_lane && w_kill)) : ((x_mem && x_load && !(x_mem_lane && kill_b)) || amo_re));
  assign dmem_we    = ce_ext && (b2_q ? b2_store : ((x_mem && x_store) || amo_we));
  assign dmem_be    = b2_q ? b2_be : x_amo ? 4'b1111 : be_win[3:0];
  assign dmem_wdata = b2_q ? b2_wdata : x_amo ? (x_sc ? amo_b : amo_res) : st_rot;

  always_ff @(posedge clk) begin
    if (rst) begin
      amo_ph <= 2'd0; resv_valid <= 1'b0;
    end else if (ce) begin
      amo_ph <= (xA_valid && x_amo && x_wait) ? amo_ph + 2'd1 : 2'd0;
      if (retA && x_lr) begin resv_valid <= 1'b1; resv_addr <= agu[31:2]; end
      else if ((retA && x_sc) || (x_mem && x_store && commitA)) resv_valid <= 1'b0;
    end
    if (ce && x_rmw && amo_ph == 2'd1) amo_old <= dmem_rdata;
    if (ce && amo_ph == 2'd0) begin
      sc_ok     <= resv_valid && (resv_addr == agu[31:2]);
      amo_mis_q <= (off != 2'b00);
    end
  end

  // ==========================================================================
  // D -> X
  // ==========================================================================
  wire vA = issA;
  wire vI = vA && !take_irq;                            // an instruction, not an interrupt
  wire vB = issB;
  wire        d_mem_b  = !(memA || dA.amo);              // the address unit serves B
  (* keep = "true" *) wire d_cf_b = !rcapA;            // its own copy, apart from the pairing
  wire        d_mul_b  = !dA.mul;
  wire [1:0]  d_selA_a = d_xs[0], d_selA_b = d_xs[1];
  wire [1:0]  d_selB_a = d_xs[2], d_selB_b = d_xs[3];
  qent_t qc; dec_t dc;
  assign qc = d_cf_b ? q1 : q0;
  assign dc = d_cf_b ? dB : dA;
  wire [31:0] pcimmC = d_cf_b ? pcimmB : pcimmA;
  wire [31:0] seqC   = d_cf_b ? seqB : seqA;
  wire [4:0]  rs1C   = qc.instr[19:15], rdC = qc.instr[11:7];
  wire        linkrs = (rs1C == 5'd1) || (rs1C == 5'd5);
  wire        linkrd = (rdC == 5'd1) || (rdC == 5'd5);
  wire [31:0] instrM = d_mem_b ? q1.instr : q0.instr;
  wire        storeM = d_mem_b ? dB.store : dA.store;

  always_ff @(posedge clk) begin
    if (rst) begin
      xA_v_q <= 1'b0; xB_v_q <= 1'b0; xA_we <= 1'b0; xB_we <= 1'b0;
      x_mem_q <= 1'b0; x_cf <= 1'b0; x_mul <= 1'b0; x_ser <= 1'b0; x_div <= 1'b0; x_amo <= 1'b0; x_lr <= 1'b0; x_sc <= 1'b0; x_rmw <= 1'b0;
    end else if (!ce) begin
    end else if (x_wait) begin
      // the pair stays: keep the operands, the pair before it leaves W
      opA_a <= xa_A; opA_b <= xb_A; opB_a <= xa_B; opB_b <= xb_B;
      selA_a <= 2'd0; selA_b <= 2'd0; selB_a <= 2'd0; selB_b <= 2'd0;
      u_agu <= agu_base; u_sd <= sd; u_ca <= ca; u_cb <= cb; u_ma <= ma; u_mb <= mb;
      sel_agu <= 2'd0; sel_sd <= 2'd0; sel_ca <= 2'd0; sel_cb <= 2'd0; sel_ma <= 2'd0; sel_mb <= 2'd0;
    end else begin
      xA_v_q   <= vA;                       xB_v_q   <= vB;
      xA_pc    <= q0.pc;                    xB_pc    <= q1.pc;
      xA_instr <= q0.instr;                 xB_instr <= q1.instr;
      xA_comp  <= q0.comp;                  xB_comp  <= q1.comp;
      xA_rd    <= rdA;                      xB_rd    <= rdB;
      xA_we    <= vI && dA.wr;              xB_we    <= vB && dB.wr;
      xA_late  <= dA.load || dA.mul || dA.div || dA.csr || dA.amo;
      xB_late  <= dB.load || dB.mul;
      xA_aop   <= is_arith(q0.instr) ? q0.instr[14:12] : 3'b000;
      xB_aop   <= is_arith(q1.instr) ? q1.instr[14:12] : 3'b000;
      xA_alt   <= dA.alt;                   xB_alt   <= dB.alt;
      xA_u     <= alu_u(is_arith(q0.instr), q0.instr[14:12], dA.alt);
      xB_u     <= alu_u(is_arith(q1.instr), q1.instr[14:12], dB.alt);
      // operand a of the ALU: 0 for LUI, JAL and JALR (JALR has its base in u_ca), pc for AUIPC
      opA_a    <= dA.passb ? 32'd0 : dA.auipc ? {q0.pc, 1'b0} : d_val[0];
      opB_a    <= dB.passb ? 32'd0 : dB.auipc ? {q1.pc, 1'b0} : d_val[2];
      opA_b    <= dA.use2 ? d_val[1] : bvalA;
      opB_b    <= dB.use2 ? d_val[3] : bvalB;
      selA_a   <= dA.passb ? 2'd0 : d_selA_a;  selA_b <= d_selA_b;  selB_a <= dB.passb ? 2'd0 : d_selB_a;  selB_b <= d_selB_b;
      // address unit
      x_mem_q    <= vI && (memA || (pairok && memB));
      x_mem_lane <= d_mem_b;
      x_load     <= d_mem_b ? dB.load : dA.load;
      x_store    <= storeM;
      x_mw       <= instrM[13:12];
      x_uns      <= instrM[14];
      x_agu_imm  <= dA.amo ? 32'd0 : storeM ? imm_s(instrM) : imm_i(instrM);
      sel_agu    <= d_mem_b ? d_selB_a : d_selA_a;
      u_agu      <= d_mem_b ? d_val[2] : d_val[0];
      u_sd       <= d_mem_b ? d_val[3] : d_val[1];
      sel_sd     <= d_mem_b ? d_selB_b : d_selA_b;
      // control transfer
      x_cf       <= vI && (rcapA || (pairok && rcapB));
      x_cf_lane  <= d_cf_b;
      x_cf_br    <= dc.br;  x_cf_jal <= dc.jal;  x_cf_jalr <= dc.jalr;
      x_cf_f3    <= qc.instr[14:12];
      x_ptaken   <= qc.ptaken;
      x_ptgt     <= qc.ptgt;
      x_tgt      <= pcimmC[31:1];
      x_seq      <= seqC[31:1];
      x_smis     <= !(dc.br || dc.jal || dc.jalr);     // not a control transfer: fetch is corrected after it
      x_bidx     <= qc.bidx;
      x_ctr      <= qc.ctr;
      x_call     <= (dc.jal || dc.jalr) && linkrd;
      x_ret      <= dc.jalr && linkrs && !linkrd;
      x_jimm     <= imm_i(qc.instr);
      sel_ca     <= d_cf_b ? d_selB_a : d_selA_a;
      u_ca       <= d_cf_b ? d_val[2] : d_val[0];
      u_cb       <= d_cf_b ? d_val[3] : d_val[1];
      sel_cb     <= d_cf_b ? d_selB_b : d_selA_b;
      // multiplier
      x_mul      <= vI && (dA.mul || (pairok && dB.mul));
      x_mul_lane <= d_mul_b;
      x_mul_f3   <= d_mul_b ? q1.instr[13:12] : q0.instr[13:12];
      sel_ma     <= d_mul_b ? d_selB_a : d_selA_a;
      u_ma       <= d_mul_b ? d_val[2] : d_val[0];
      u_mb       <= d_mul_b ? d_val[3] : d_val[1];
      sel_mb     <= d_mul_b ? d_selB_b : d_selA_b;
      // alone
      x_ser      <= dA.ser || take_irq;
      x_csr      <= dA.csr;   x_ecall <= dA.ecall;  x_ebreak <= dA.ebreak;  x_mret <= dA.mret;
      x_ill      <= dA.ill;   x_amo   <= dA.amo && !take_irq;    x_div    <= dA.div && !take_irq;
      x_lr       <= dA.amo && !take_irq && (q0.instr[31:27] == 5'b00010);
      x_sc       <= dA.amo && !take_irq && (q0.instr[31:27] == 5'b00011);
      x_rmw      <= dA.amo && !take_irq && (q0.instr[31:28] != 4'b0001);
      x_int      <= take_irq; x_int_cause <= irq_cause;
    end
  end

  // ==========================================================================
  // X -> W
  // ==========================================================================
  wire spec = x_div || x_csr || x_amo;
  // multiplier: partial products at the end of X, sum in W
  wire               mul_sa = (x_mul_f3 == 2'b01) || (x_mul_f3 == 2'b10);
  wire               mul_sb = (x_mul_f3 == 2'b01);
  wire signed [16:0] mul_ah = {mul_sa & ma[31], ma[31:16]};
  wire signed [16:0] mul_bh = {mul_sb & mb[31], mb[31:16]};
  wire signed [16:0] mul_al = {1'b0, ma[15:0]};
  wire signed [16:0] mul_bl = {1'b0, mb[15:0]};
  (* use_dsp = "yes" *) logic signed [33:0] mul_ll, mul_lh, mul_hl, mul_hh;
  logic [31:0] ld_w0;                       // first word of a crossing load, rotated
  always_ff @(posedge clk) if (rst || ce) begin
    mul_ll <= mul_al * mul_bl; mul_lh <= mul_al * mul_bh;
    mul_hl <= mul_ah * mul_bl; mul_hh <= mul_ah * mul_bh;
    if (rst) begin
      wA_valid <= 1'b0; wB_v_q <= 1'b0; wA_we <= 1'b0; wB_we_q <= 1'b0;
    end else begin
      wA_valid <= commitA && !x_int && !to_debug;
      wB_v_q   <= commitB;
      wA_we    <= xA_we && retA;
      wB_we_q  <= xB_we && commitB;
    end
    wA_trap  <= x_trapc;     w_cf_a   <= x_cf && !x_cf_lane;
    wA_rd    <= xA_rd;       wB_rd    <= xB_rd;
    wA_alu   <= yA;          wB_alu   <= yB;
    wA_pc    <= xA_pc;       wB_pc    <= xB_pc;
    wA_instr <= xA_instr;    wB_instr <= xB_instr;
    wA_rsel  <= spec ? 2'd3 : (x_mem && x_load && !x_mem_lane) ? 2'd1 : (x_mul && !x_mul_lane) ? 2'd2 : 2'd0;
    wA_late  <= !spec && ((x_mem && x_load && !x_mem_lane) || (x_mul && !x_mul_lane));
    wB_late  <= (x_mem && x_load && x_mem_lane) || (x_mul && x_mul_lane);
    wB_rsel  <= (x_mem && x_load && x_mem_lane) ? 2'd1 : (x_mul && x_mul_lane) ? 2'd2 : 2'd0;
    w_spec_val <= x_div ? div_result : x_csr ? csr_rdata :
                  x_sc ? {31'b0, !sc_ok} : x_lr ? dmem_rdata : amo_old;
    w_mw     <= x_mw;  w_uns <= x_uns;  w_off <= off;  w_slane <= off + {1'b0, x_mw[0]};  w_two <= xing;
    w_mul_hi <= (x_mul_f3 != 2'b00);
  end

  // ==========================================================================
  // W
  // ==========================================================================
  wire signed [34:0] mul_mid = mul_lh + mul_hl;
  wire        [63:0] mul_p   = {mul_hh[31:0], mul_ll[31:0]} + {{13{mul_mid[34]}}, mul_mid, 16'b0};
  wire        [31:0] mul_res = w_mul_hi ? mul_p[63:32] : mul_p[31:0];
  // The word is rotated so that the addressed byte comes first. Of a crossing load the bytes
  // before the boundary come from the first word.
  logic [31:0] ld_rot;
  always_comb begin
    unique case (w_off)
      2'd0:    ld_rot = dmem_rdata;
      2'd1:    ld_rot = {dmem_rdata[7:0],  dmem_rdata[31:8]};
      2'd2:    ld_rot = {dmem_rdata[15:0], dmem_rdata[31:16]};
      default: ld_rot = {dmem_rdata[23:0], dmem_rdata[31:24]};
    endcase
  end
  always_ff @(posedge clk) if (ce_ext && b2_q) ld_w0 <= ld_rot;
  // Each byte: from the memory, from the first word, or the sign, whose place is known before
  // the data. The product joins what comes from registers.
  wire [3:0]  lb_mem  = {{2{w_mw == 2'd2}}, w_mw != 2'd0, 1'b1};                 // bytes that are loaded
  wire [3:0]  lb_w0   = w_two ? (4'b1111 >> w_off) & lb_mem : 4'b0000;           // of them, from the first word
  wire        ld_sgn  = !w_uns && dmem_rdata[{w_slane, 3'b111}];
  wire        w_ismul = (wA_rsel == 2'd2) || (wB_rsel == 2'd2);
  logic [31:0] w_load, late_d;
  always_comb for (int i = 0; i < 4; i++) begin
    w_load[8*i +: 8] = lb_w0[i] ? ld_w0[8*i +: 8] : lb_mem[i] ? ld_rot[8*i +: 8] : {8{ld_sgn}};
    late_d[8*i +: 8] = ({8{!w_ismul && lb_mem[i] && !lb_w0[i]}} & ld_rot[8*i +: 8]) | ({8{!w_ismul && !lb_mem[i] && ld_sgn}})
                     | (w_ismul ? mul_res[8*i +: 8] : ({8{lb_w0[i]}} & ld_w0[8*i +: 8]));
  end
  always_comb begin
    unique case (wA_rsel)
      2'd1:    wA_res = w_load;
      2'd2:    wA_res = mul_res;
      2'd3:    wA_res = w_spec_val;
      default: wA_res = wA_alu;
    endcase
    unique case (wB_rsel)
      2'd1:    wB_res = w_load;
      2'd2:    wB_res = mul_res;
      default: wB_res = wB_alu;
    endcase
  end

  // The register file is written one cycle later, from registers. A pair has at most one
  // late result.
  always_ff @(posedge clk) begin
    if (rst) begin qA_we <= 1'b0; qB_we <= 1'b0; end
    else if (ce) begin qA_we <= wA_we; qB_we <= wB_we; end
    if (ce) begin
      qA_rd <= wA_rd; qB_rd <= wB_rd; qA_res <= wA_early; qB_res <= wB_alu;
      qA_late <= wA_late; qB_late <= wB_late;
      late_q <= late_d;
    end
  end

  assign retA_valid = ce && wA_valid; assign retA_pc = {wA_pc, 1'b0}; assign retA_instr = wA_instr;
  assign retA_rd_we = wA_we;    assign retA_rd = wA_rd;         assign retA_val   = wA_res;
  assign retB_valid = ce && wB_valid; assign retB_pc = {wB_pc, 1'b0}; assign retB_instr = wB_instr;
  assign retB_rd_we = wB_we;    assign retB_rd = wB_rd;         assign retB_val   = wB_res;

  // ==========================================================================
  // Debug port: halt, register and dcsr/dpc access, resume
  // The core stops taking instructions, the pipeline runs empty, then it is halted.
  // ==========================================================================
`ifdef RISCV_DEBUG
  logic            halt_req, dpc_cap_valid;
  logic [31:1]     dpc_cap;
  logic [2:0]      dcsr_cause;
  assign dbg_halted     = dbg_mode;
  assign dbg_freeze     = dbg_mode | halt_req | (dbg_haltreq & ~dbg_mode);
  assign dbg_resume_now = dbg_mode & dbg_resumereq;
  wire [31:0] dcsr_val  = {4'd4, 12'd0, dcsr_ebreakm, 6'd0, dcsr_cause, 3'd0, 1'b0, 2'b11};
  wire pipe_empty = !xA_valid && !wA_valid && !wB_valid && !qA_we && !qB_we && !rdr_q;
  assign dbg_ar_rdata = !dbg_ar_csr             ? rf_rd[0]
                      : (dbg_ar_regno == 12'h7b0) ? dcsr_val
                      : (dbg_ar_regno == 12'h7b1) ? {dpc, 1'b0}
                      :                             32'd0;
  always_ff @(posedge clk) begin
    if (rst) begin
      dbg_mode <= 1'b0; halt_req <= 1'b0; dpc <= '0; dpc_cap <= '0; dpc_cap_valid <= 1'b0;
      dcsr_ebreakm <= 1'b0; dcsr_cause <= 3'd0; dbg_ar_busy <= 1'b0; dbg_ar_done <= 1'b0;
    end else if (ce) begin
      dbg_ar_done <= 1'b0;
      if (dbg_do) begin
        dbg_ar_busy <= 1'b1; dbg_ar_done <= 1'b1;
        if (dbg_ar_write && dbg_ar_csr) unique case (dbg_ar_regno)
          12'h7b0: dcsr_ebreakm <= dbg_ar_wdata[15];
          12'h7b1: dpc          <= dbg_ar_wdata[31:1];
          default: ;
        endcase
      end
      if (!dbg_ar_valid) dbg_ar_busy <= 1'b0;
      if (!dbg_mode) begin
        if (dbg_haltreq) halt_req <= 1'b1;
        // EBREAK with dcsr.ebreakm: halt with dpc at the EBREAK; it does not execute
        if (commitA && to_debug) begin halt_req <= 1'b1; dpc_cap <= xA_pc; dpc_cap_valid <= 1'b1; end
      end
      if (halt_req && !dbg_mode && pipe_empty) begin
        dbg_mode      <= 1'b1;
        halt_req      <= 1'b0;
        dpc           <= dpc_cap_valid ? dpc_cap : q0v ? q0.pc : f_pc;
        dcsr_cause    <= dpc_cap_valid ? 3'd1 : 3'd3;
        dpc_cap_valid <= 1'b0;
      end
      if (dbg_resume_now) dbg_mode <= 1'b0;
    end
  end
`else
  assign dbg_freeze = 1'b0; assign dbg_mode = 1'b0; assign dbg_resume_now = 1'b0; assign dpc = '0;
`endif

  // ==========================================================================
  // RVFI: channel 0 = A (older), channel 1 = B
  // ==========================================================================
`ifdef RISCV_FORMAL
  logic [63:0] rvfi_order_r;
  logic [4:0]  fA_rs1, fA_rs2, fB_rs1, fB_rs2;
  logic [31:0] fA_v1, fA_v2, fB_v1, fB_v2, f_maddr, f_mwdata;
  logic [31:1] fA_pcw, fB_pcw;
  logic [3:0]  f_rmask, f_wmask;
  logic        f_mlane, f_intr;
  dec_t fdA, fdB;
  assign fdA = dec(xA_instr);
  assign fdB = dec(xB_instr);
  wire [31:1] xA_seq = xA_pc + (xA_comp ? 31'd1 : 31'd2);
  wire [31:1] xB_seq = xB_pc + (xB_comp ? 31'd1 : 31'd2);
  wire [3:0]  f_mask = x_amo ? 4'b1111 : be_win[3:0];      // first word
  always_ff @(posedge clk) begin
    if (rst) begin rvfi_order_r <= 64'd0; f_intr <= 1'b0; end
    else if (ce) begin
      rvfi_order_r <= rvfi_order_r + {63'd0, wA_valid} + {63'd0, wB_valid};
      if (x_trap && x_int) f_intr <= 1'b1; else if (wA_valid) f_intr <= 1'b0;
    end
    if (ce) begin
    fA_rs1 <= fdA.use1 ? xA_instr[19:15] : 5'd0;  fA_rs2 <= fdA.use2 ? xA_instr[24:20] : 5'd0;
    fB_rs1 <= fdB.use1 ? xB_instr[19:15] : 5'd0;  fB_rs2 <= fdB.use2 ? xB_instr[24:20] : 5'd0;
    fA_v1 <= (x_cf_jalr && !x_cf_lane) ? ca : xa_A; fA_v2 <= xb_A;
    fB_v1 <= (x_cf_jalr &&  x_cf_lane) ? ca : xa_B; fB_v2 <= xb_B;
    fA_pcw <= x_trapc ? mtvec_w[31:1] : (x_ser && x_mret) ? mepc_w[31:1] : (x_cf && !x_cf_lane) ? cf_next : xA_seq;
    fB_pcw <= (x_cf && x_cf_lane) ? cf_next : xB_seq;
    f_maddr  <= dmem_addr;  f_mwdata <= dmem_wdata;  f_mlane <= x_mem && x_mem_lane;
    f_rmask  <= ((x_mem && x_load) || (x_amo && !x_sc && !amo_mis_q)) ? f_mask : 4'd0;
    f_wmask  <= dmem_we ? dmem_be : 4'd0;
    end
  end
  assign rvfi_valid[0] = ce && wA_valid;      assign rvfi_valid[1] = ce && wB_valid;
  assign rvfi_order[0] = rvfi_order_r;        assign rvfi_order[1] = rvfi_order_r + 64'd1;
  assign rvfi_insn[0]  = wA_instr;            assign rvfi_insn[1]  = wB_instr;
  assign rvfi_trap[0]  = wA_trap;             assign rvfi_trap[1]  = 1'b0;
  assign rvfi_halt[0]  = 1'b0;                assign rvfi_halt[1]  = 1'b0;
  assign rvfi_intr[0]  = f_intr;              assign rvfi_intr[1]  = 1'b0;
  assign rvfi_mode[0]  = 2'b11;               assign rvfi_mode[1]  = 2'b11;
  assign rvfi_ixl[0]   = 2'b01;               assign rvfi_ixl[1]   = 2'b01;
  assign rvfi_rs1_addr[0] = fA_rs1;           assign rvfi_rs1_addr[1] = fB_rs1;
  assign rvfi_rs2_addr[0] = fA_rs2;           assign rvfi_rs2_addr[1] = fB_rs2;
  assign rvfi_rs1_rdata[0] = (fA_rs1 == 5'd0) ? 32'd0 : fA_v1;
  assign rvfi_rs2_rdata[0] = (fA_rs2 == 5'd0) ? 32'd0 : fA_v2;
  assign rvfi_rs1_rdata[1] = (fB_rs1 == 5'd0) ? 32'd0 : fB_v1;
  assign rvfi_rs2_rdata[1] = (fB_rs2 == 5'd0) ? 32'd0 : fB_v2;
  assign rvfi_rd_addr[0]  = wA_we ? wA_rd : 5'd0;    assign rvfi_rd_addr[1]  = wB_we ? wB_rd : 5'd0;
  assign rvfi_rd_wdata[0] = wA_we ? wA_res : 32'd0;  assign rvfi_rd_wdata[1] = wB_we ? wB_res : 32'd0;
  assign rvfi_pc_rdata[0] = {wA_pc, 1'b0};    assign rvfi_pc_rdata[1] = {wB_pc, 1'b0};
  assign rvfi_pc_wdata[0] = {fA_pcw, 1'b0};   assign rvfi_pc_wdata[1] = {fB_pcw, 1'b0};
  assign rvfi_mem_addr[0]  = f_mlane ? 32'd0 : f_maddr;   assign rvfi_mem_addr[1]  = f_mlane ? f_maddr : 32'd0;
  assign rvfi_mem_rmask[0] = f_mlane ? 4'd0 : f_rmask;    assign rvfi_mem_rmask[1] = f_mlane ? f_rmask : 4'd0;
  assign rvfi_mem_wmask[0] = f_mlane ? 4'd0 : f_wmask;    assign rvfi_mem_wmask[1] = f_mlane ? f_wmask : 4'd0;
  assign rvfi_mem_rdata[0] = dmem_rdata;      assign rvfi_mem_rdata[1] = dmem_rdata;
  assign rvfi_mem_wdata[0] = f_mlane ? 32'd0 : f_mwdata;  assign rvfi_mem_wdata[1] = f_mlane ? f_mwdata : 32'd0;
`endif
endmodule
