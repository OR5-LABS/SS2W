// ============================================================================
// ss2w_fetch.sv - fetch stage of SS2W: two instructions per cycle from a clocked memory.
//
// The instruction memory returns one even and one odd word per cycle, one clock after the
// addresses: the word of the fetch address and the word after it. From these 8 bytes the
// stage takes up to two instructions (16 or 32 bits each, at any halfword), predicts both
// and puts them into a queue of four. Decode takes one or two from its head.
//
// The next address depends on registers, on the length bits of the fetched halfwords and on
// the predictor outputs only. The predictor lives in block RAM that is read with the same
// addresses as the instruction memory: per word one target entry (BTB) and one 2-bit
// counter (gshare). Every prediction is checked by the core; a wrong, stale or aliased
// entry costs time, never correctness. A correction (rdr) takes one cycle here.
// ============================================================================
`include "ss2w_pkg.sv"

module ss2w_fetch
  import ss2w_pkg::*;
#(
  parameter logic [31:0] RESET_PC = 32'h0000_0000,
  parameter bit          RVC_PAIR = 1'b1,   // a 16-bit instruction can be one of the two
  parameter int unsigned BTB_BITS = 9,      // index bits of each of the two target banks
  parameter int unsigned BTB_TAG  = 8
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        ce,                   // 0: the core stands still (memory wait)
  output logic [31:0] imem_addr_e,          // address of an even word (bit 2 = 0)
  output logic [31:0] imem_addr_o,          // address of an odd word  (bit 2 = 1)
  input  logic [31:0] imem_rdata_e,         // one clock later
  input  logic [31:0] imem_rdata_o,
  // correction from the core, from registers
  input  logic        rdr,
  input  logic [31:1] rdr_tgt,
  // queue head
  output logic        q0_valid, q1_valid,
  output qent_t       q0, q1,
  input  logic [1:0]  pop,                  // instructions taken this cycle
  output logic [31:1] f_pc,                 // next instruction that is not yet in the queue
  // training, from registers: the control transfer that left execute
  input  logic        t_en,
  input  logic [31:1] t_pc,
  input  logic [1:0]  t_type,               // BT_NONE removes the entry
  input  logic        t_call,
  input  logic        t_cond,               // conditional branch: counter and history
  input  logic        t_taken,
  input  logic [31:1] t_tgt,
  input  logic [BHTW-1:0] t_bidx,
  input  logic [1:0]  t_ctr,
  // return stack as execute sees it: one cycle after a call or return left X
  input  logic        x_push, x_pop,
  input  logic [31:1] x_link
);
  // An address comes with the index of the even word to read for it (te, the word itself or
  // the one after it), so that no adder lies between a prediction and the memories.
  function automatic logic [31:3] evn(input logic [31:1] a); evn = a[31:3] + {28'd0, a[2]}; endfunction
  localparam int unsigned EW = 2 + 1 + 1 + BTB_TAG + 31 + 29;   // type, call, halfword, tag, target, even index: 72 bits
  typedef struct packed {
    logic [1:0]         typ;
    logic               call;
    logic               hw;                 // the instruction starts in the upper half
    logic [BTB_TAG-1:0] tag;
    logic [31:1]        tgt;
    logic [31:3]        te;
  } bent_t;

  // ---- current block ---------------------------------------------------------
  logic [31:1] pc_q;                        // first instruction of the block on the memory outputs
  assign f_pc = pc_q;
  wire [29:0] wa = pc_q[31:2];
  wire        p0 = pc_q[1];
  wire        b0 = wa[0];
  wire [28:0] h  = wa[29:1];
  wire [28:0] h1 = h + 29'd1;
  wire [28:0] h2 = h + 29'd2;
  wire [29:0] wa1 = b0 ? {h1, 1'b0} : {h, 1'b1};      // word after wa
  wire [29:0] wa2 = {h1, b0};

  wire [31:0] w0 = b0 ? imem_rdata_o : imem_rdata_e;
  wire [31:0] w1 = b0 ? imem_rdata_e : imem_rdata_o;
  wire [15:0] hw0 = w0[15:0], hw1 = w0[31:16], hw2 = w1[15:0], hw3 = w1[31:16];

  // 16-bit codes of Zcb are not part of this core: they trap like every other code that
  // does not exist. An illegal 16-bit code goes on unexpanded, so that mtval shows it.
  function automatic logic zcb(input logic [15:0] r);
    zcb = (r[1:0] == 2'b00 && r[15:13] == 3'b100) || (r[1:0] == 2'b01 && r[15:10] == 6'b100111);
  endfunction

  // ---- first instruction -------------------------------------------------------
  wire [15:0] r0  = p0 ? hw1 : hw0;
  wire [31:0] wd0 = p0 ? {hw2, hw1} : {hw1, hw0};
  wire        c0  = (r0[1:0] != 2'b11);
  logic [31:0] e0; logic e0c, e0i;
  three_sipp_esr_rvc u_rvc0 (.instr16(r0), .instr32(e0), .is_compressed(e0c), .decomp_illegal(e0i));
  wire [31:0] i0 = c0 ? ((e0i || zcb(r0)) ? {16'd0, r0} : e0) : wd0;

  // ---- second instruction: one halfword after a 16-bit one, two after a 32-bit one ---
  wire [15:0] r1c  = p0 ? hw2 : hw1;                  // after a 16-bit instruction
  wire [31:0] wd1c = p0 ? {hw3, hw2} : {hw2, hw1};
  wire [15:0] r1n  = p0 ? hw3 : hw2;                  // after a 32-bit instruction
  wire [31:0] wd1n = w1;                              // complete only when it starts at hw2
  logic [31:0] i1; logic c1, avail1;
  generate if (RVC_PAIR) begin : g_pair
    logic [31:0] e1c, e1n; logic e1cc, e1ci, e1nc, e1ni;
    three_sipp_esr_rvc u_rvc1c (.instr16(r1c), .instr32(e1c), .is_compressed(e1cc), .decomp_illegal(e1ci));
    three_sipp_esr_rvc u_rvc1n (.instr16(r1n), .instr32(e1n), .is_compressed(e1nc), .decomp_illegal(e1ni));
    wire c1c = (r1c[1:0] != 2'b11), c1n = (r1n[1:0] != 2'b11);
    assign c1     = c0 ? c1c : c1n;
    assign avail1 = c0 || !p0 || c1n;
    assign i1     = c0 ? (c1c ? ((e1ci || zcb(r1c)) ? {16'd0, r1c} : e1c) : wd1c)
                       : (c1n ? ((e1ni || zcb(r1n)) ? {16'd0, r1n} : e1n) : wd1n);
  end else begin : g_nopair
    assign c1     = 1'b0;
    assign avail1 = !c0 && !p0 && (hw2[1:0] == 2'b11);
    assign i1     = wd1n;
  end endgenerate

  wire [2:0] n0 = {2'b00, p0} + (c0 ? 3'd1 : 3'd2);   // halfword after the first instruction
  wire [2:0] n1 = n0 + (c1 ? 3'd1 : 3'd2);
  wire [31:1] pc1 = (n0 == 3'd1) ? {wa, 1'b1} : {wa1, n0[0]};
  wire [31:1] pc2 = (n1 == 3'd4) ? {wa2, 1'b0} : {wa1, n1[0]};   // n1 = 2, 3 or 4

  // ---- predictor outputs ---------------------------------------------------------
  bent_t bt_e, bt_o;                         // entries of the even and the odd word
  logic [1:0] bh_e, bh_o;
  logic [BHTW-1:0] bix_e_q, bix_o_q;         // counter addresses that were read
  bent_t ent0, ent1;
  assign ent0 = b0 ? bt_o : bt_e;
  assign ent1 = b0 ? bt_e : bt_o;
  wire [1:0] ctr0 = b0 ? bh_o : bh_e, ctr1 = b0 ? bh_e : bh_o;
  wire [BHTW-1:0] bix0 = b0 ? bix_o_q : bix_e_q, bix1 = b0 ? bix_e_q : bix_o_q;
  // index of a word in its bank: word address without bit 0; the tag are the bits above
  wire [BTB_TAG-1:0] tag0 = h[BTB_BITS +: BTB_TAG];
  wire [BTB_TAG-1:0] tag1 = b0 ? h1[BTB_BITS +: BTB_TAG] : h[BTB_BITS +: BTB_TAG];
  wire m0 = (ent0.typ != BT_NONE) && (ent0.tag == tag0);
  wire m1 = (ent1.typ != BT_NONE) && (ent1.tag == tag1);

  logic [59:0] ras [0:7];                    // {address, even index}
  logic [31:1] ras_top;
  logic [31:3] ras_te;
  logic [2:0]  fptr, xptr;
  logic [3:0]  fcnt, xcnt;
  wire         ras_ok = (fcnt != 4'd0);
  function automatic logic tk(input logic [1:0] typ, input logic [1:0] ctr, input logic rok);
    tk = (typ == BT_JUMP) || (typ == BT_RET && rok) || (typ == BT_BRANCH && ctr[1]);
  endfunction
  // the second instruction lies in the first word only after a 16-bit one at hw0
  wire   x1w0 = c0 && !p0;
  bent_t entx; assign entx = x1w0 ? ent0 : ent1;
  wire [1:0] ctrx = x1w0 ? ctr0 : ctr1;
  wire [BHTW-1:0] bixx = x1w0 ? bix0 : bix1;
  // "a taken transfer is predicted at halfword k of the block", from the predictor alone
  wire tkw0 = m0 && tk(ent0.typ, ctr0, ras_ok), tkw1 = m1 && tk(ent1.typ, ctr1, ras_ok);
  wire [3:0] tkp = {tkw1 && ent1.hw, tkw1 && !ent1.hw, tkw0 && ent0.hw, tkw0 && !ent0.hw};
  wire t0 = p0 ? tkp[1] : tkp[0];
  wire t1 = p0 ? (c0 ? tkp[2] : tkp[3]) : (c0 ? tkp[1] : tkp[2]);
  wire [31:1] tgt0 = (ent0.typ == BT_RET) ? ras_top : ent0.tgt;
  wire [31:1] tgt1 = (entx.typ == BT_RET) ? ras_top : entx.tgt;

  // ---- queue -------------------------------------------------------------------
  // A shift queue: the two oldest instructions are always in ent[0] and ent[1], so decode
  // starts from registers.
  qent_t      ent [0:3];
  logic [2:0] cnt;
  wire push0 = !rdr && (cnt <= 3'd3);
  wire push1 = push0 && (cnt <= 3'd2) && avail1 && !t0;
  assign q0 = ent[0];
  assign q1 = ent[1];
  assign q0_valid = (cnt != 3'd0);
  assign q1_valid = (cnt >= 3'd2);
  qent_t n_i0, n_i1;
  always_comb begin
    n_i0 = '{instr: i0, pc: pc_q, comp: c0, ptaken: t0, ptgt: tgt0, bidx: bix0, ctr: ctr0};
    n_i1 = '{instr: i1, pc: pc1,  comp: c1, ptaken: t1, ptgt: tgt1, bidx: bixx, ctr: ctrx};
  end
  // place i after 0, 1 or 2 instructions have left; the late signal pop selects last
  function automatic qent_t place(input int i, input logic [2:0] c, input qent_t held, a, b);
    place = (3'(i) < c) ? held : (3'(i) == c) ? a : b;
  endfunction
  always_ff @(posedge clk) begin
    if (rst || rdr) cnt <= 3'd0;
    else if (ce)    cnt <= cnt + {2'b0, push0} + {2'b0, push1} - {1'b0, pop};
    if (ce) for (int i = 0; i < 4; i++)
      ent[i] <= pop[1] ? place(i + 2, cnt, (i < 2) ? ent[(i + 2) & 3] : n_i0, n_i0, n_i1)
              : pop[0] ? place(i + 1, cnt, (i < 3) ? ent[(i + 1) & 3] : n_i0, n_i0, n_i1)
              :          place(i,     cnt, ent[i], n_i0, n_i1);
  end

  // ---- next address ----------------------------------------------------------------
  // All candidates are ready early, one of six select lines picks the address at the end:
  // correction, target of the entry of the first or of the second word, or 0, 1 or 2 words
  // further on. The select lines come straight from the lengths and the predictions.
  wire [28:0] hb = b0 ? h1 : h, hb1 = b0 ? h2 : h1;   // even index of the words wa and wa2; h1 is that of wa1
  wire room1 = (cnt <= 3'd3), room2 = (cnt <= 3'd2);
  wire tw0   = room1 && (t0 || (room2 && x1w0 && t1));
  wire tw1   = room2 && !t0 && !x1w0 && avail1 && t1;
  wire notk  = !tw0 && !tw1;
  // words to go on when nothing is predicted taken
  wire [2:0] n = (room2 && avail1) ? n1 : room1 ? n0 : {2'b00, p0};
  wire [5:0] asel = {rdr, !rdr && tw0, !rdr && tw1, !rdr && notk && n[2], !rdr && notk && n[1] && !n[2], !rdr && notk && n[2:1] == 2'd0};
  wire [31:1] tw0_tgt = (ent0.typ == BT_RET) ? ras_top : ent0.tgt, tw1_tgt = (ent1.typ == BT_RET) ? ras_top : ent1.tgt;
  wire [31:3] tw0_te  = (ent0.typ == BT_RET) ? ras_te  : ent0.te,  tw1_te  = (ent1.typ == BT_RET) ? ras_te  : ent1.te;
  function automatic logic [28:0] pick(input logic [5:0] s, input logic [28:0] c5, c4, c3, c2, c1, c0);
    pick = ({29{s[5]}} & c5) | ({29{s[4]}} & c4) | ({29{s[3]}} & c3) | ({29{s[2]}} & c2) | ({29{s[1]}} & c1) | ({29{s[0]}} & c0);
  endfunction
  wire [28:0] r_ei = evn(rdr_tgt), r_oi = rdr_tgt[31:3];
  wire [28:0] h01  = b0 ? h1 : h;                     // odd index of the word wa1
  wire [28:0] ei = pick(asel, r_ei, tw0_te,        tw1_te,        hb1, h1,  hb);
  wire [28:0] oi = pick(asel, r_oi, tw0_tgt[31:3], tw1_tgt[31:3], h1,  h01, h);
  wire [31:1] pc_n = rdr ? rdr_tgt : tw0 ? tw0_tgt : tw1 ? tw1_tgt :
                     n[2] ? {wa2, 1'b0} : n[1] ? {wa1, n[0]} : {wa, n[0]};
  assign imem_addr_e = {ei, 3'b000};
  assign imem_addr_o = {oi, 3'b100};
  always_ff @(posedge clk) if (rst) pc_q <= RESET_PC[31:1]; else if (ce) pc_q <= pc_n;

  // ---- predictor memories -------------------------------------------------------------
  logic [BHTW-1:0] ghist;
  // the history is mixed in before the selection, not behind it
  wire [28:0] gh = 29'(ghist);
  wire [28:0] bix_ew = pick(asel, r_ei ^ gh, tw0_te ^ gh, tw1_te ^ gh, hb1 ^ gh, h1 ^ gh, hb ^ gh);
  wire [28:0] bix_ow = pick(asel, r_oi ^ gh, tw0_tgt[31:3] ^ gh, tw1_tgt[31:3] ^ gh, h1 ^ gh, h01 ^ gh, h ^ gh);
  wire [BHTW-1:0] bix_e = bix_ew[BHTW-1:0], bix_o = bix_ow[BHTW-1:0];
  (* ram_style = "block" *) logic [EW-1:0] btb_e [0:(1<<BTB_BITS)-1];
  (* ram_style = "block" *) logic [EW-1:0] btb_o [0:(1<<BTB_BITS)-1];
  (* ram_style = "block" *) logic [1:0]    bht_e [0:(1<<BHTW)-1];
  (* ram_style = "block" *) logic [1:0]    bht_o [0:(1<<BHTW)-1];
  integer ii;
  initial begin
    for (ii = 0; ii < (1<<BTB_BITS); ii = ii + 1) begin btb_e[ii] = '0; btb_o[ii] = '0; end
    for (ii = 0; ii < (1<<BHTW); ii = ii + 1) begin bht_e[ii] = 2'b01; bht_o[ii] = 2'b01; end
  end
  wire        t_odd  = t_pc[2];
  wire [BTB_BITS-1:0] t_bix = t_pc[3 +: BTB_BITS];
  bent_t t_ent;
  assign t_ent = '{typ: t_type, call: t_call, hw: t_pc[1], tag: t_pc[3 + BTB_BITS +: BTB_TAG], tgt: t_tgt, te: evn(t_tgt)};
  wire        btb_we = ce && t_en && (t_taken || t_type == BT_NONE);
  wire        bht_we = ce && t_en && t_cond;
  wire [1:0]  ctr_n  = t_taken ? ((t_ctr == 2'b11) ? 2'b11 : t_ctr + 2'b01)
                               : ((t_ctr == 2'b00) ? 2'b00 : t_ctr - 2'b01);
  always_ff @(posedge clk) begin
    if (btb_we && !t_odd) btb_e[t_bix] <= t_ent;
    if (btb_we &&  t_odd) btb_o[t_bix] <= t_ent;
    if (bht_we && !t_odd) bht_e[t_bidx] <= ctr_n;
    if (bht_we &&  t_odd) bht_o[t_bidx] <= ctr_n;
    if (ce) begin
      bt_e <= btb_e[ei[BTB_BITS-1:0]];
      bt_o <= btb_o[oi[BTB_BITS-1:0]];
      bh_e <= bht_e[bix_e];
      bh_o <= bht_o[bix_o];
      bix_e_q <= bix_e;
      bix_o_q <= bix_o;
    end
    if (rst) ghist <= '0;
    else if (bht_we) ghist <= {ghist[BHTW-2:0], t_taken};
  end

  // ---- return stack ----------------------------------------------------------------------
  // Fetch pushes and pops as it predicts; execute keeps the pointer of the instructions that
  // really ran and writes their return addresses too. A correction restores the pointer.
  wire f_first  = push0 && t0;
  wire f_second = push1 && t1;
  wire f_push = (f_first && ent0.call) || (f_second && entx.call);
  wire f_pop  = ((f_first && ent0.typ == BT_RET) || (f_second && entx.typ == BT_RET)) && !f_push;
  wire [31:1] f_link = f_first ? pc1 : pc2;
  wire [2:0]  nl     = f_first ? n0 : n1;
  wire [31:3] f_le   = (nl[2:1] == 2'd0) ? hb : (nl[2:1] == 2'd1) ? h1 : hb1;
  wire [2:0] fbelow = fptr - 3'd2;
  wire       xpop_ok = x_pop && !x_push && (xcnt != 4'd0);
  wire [2:0] xptr_n  = x_push ? xptr + 3'd1 : xpop_ok ? xptr - 3'd1 : xptr;
  wire [3:0] xcnt_n  = x_push ? ((xcnt != 4'd8) ? xcnt + 4'd1 : xcnt) : xpop_ok ? xcnt - 4'd1 : xcnt;
  wire [2:0] xtop    = xptr_n - 3'd1;
  always_ff @(posedge clk) begin
    if (ce && f_push) ras[fptr] <= {f_link, f_le};
    if (ce && x_push) ras[xptr] <= {x_link, evn(x_link)};
    if (rst) begin
      fptr <= '0; fcnt <= '0; xptr <= '0; xcnt <= '0; ras_top <= '0; ras_te <= '0;
    end else if (ce) begin
      xptr <= xptr_n; xcnt <= xcnt_n;
      if (rdr) begin
        // the correction and the report of the instruction that caused it arrive together
        fptr <= xptr_n; fcnt <= xcnt_n; {ras_top, ras_te} <= x_push ? {x_link, evn(x_link)} : ras[xtop];
      end else if (f_push) begin
        ras_top <= f_link; ras_te <= f_le; fptr <= fptr + 3'd1; if (fcnt != 4'd8) fcnt <= fcnt + 4'd1;
      end else if (f_pop) begin
        {ras_top, ras_te} <= ras[fbelow]; fptr <= fptr - 3'd1; fcnt <= fcnt - 4'd1;
      end
    end
  end
endmodule
