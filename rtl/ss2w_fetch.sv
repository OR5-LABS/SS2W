// ============================================================================
// ss2w_fetch.sv - fetch of SS2W: two instructions per cycle from a clocked memory.
//
//   F1  reads a block of two neighbouring words. The next block follows from the predictor
//       alone: the target of the first predicted transfer in the block, or the next 8 bytes.
//       What the block contains is not looked at, so nothing but the predictor lies between
//       two memory accesses.
//   HB  halfword buffer (8 entries) behind the memory outputs.
//   F2  cuts up to two instructions of 16 or 32 bits out of the buffer, expands them, and
//       puts them into a queue of four. Decode takes one or two from its head.
//
// The predictor (one target entry per word and one 2-bit gshare counter per word, in block
// RAM) is read with the addresses of the instruction memory. An entry belongs to the LAST
// halfword of the branch or jump, so everything up to it is fetched before the target.
// The core checks every prediction; a wrong, stale or aliased entry costs time, never
// correctness. An entry that would cut a 32-bit instruction in two makes the stage fetch
// that instruction again without prediction.
// ============================================================================
`include "ss2w_pkg.sv"

module ss2w_fetch
  import ss2w_pkg::*;
#(
  parameter logic [31:0] RESET_PC = 32'h0000_0000,
  parameter bit          RVC_PAIR = 1'b1,   // a 16-bit instruction can be one of the two
  parameter int unsigned BTB_BITS = 9,      // index bits of each of the two target banks
  parameter int unsigned BTB_TAG  = 6
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        ce,                   // 0: the core stands still (memory wait)
  output logic [31:0] imem_addr_e,          // address of an even word (bit 2 = 0)
  output logic [31:0] imem_addr_o,          // address of an odd word  (bit 2 = 1)
  input  logic [31:0] imem_rdata_e,         // one clock later
  input  logic [31:0] imem_rdata_o,
  // correction from the core, from registers; high in the first cycle after reset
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
  input  logic        t_comp,               // it is a 16-bit instruction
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
  localparam int unsigned EW = 2 + 1 + 1 + BTB_TAG + 31 + 29;   // 72 bits
  typedef struct packed {
    logic [1:0]         typ;
    logic               call;
    logic               hw;                 // the instruction ends in the upper half of the word
    logic [BTB_TAG-1:0] tag;
    logic [31:1]        tgt;
    logic [31:3]        te;
  } bent_t;

  // ==========================================================================
  // F1 : block on the memory outputs, next block
  // ==========================================================================
  logic [31:1] pc_q;                        // first halfword of the block
  logic        blk_v, nopred;               // the outputs hold a block; do not predict in it
  logic        irdr;                        // fetch again from pc_a (see bad0)
  logic [31:1] pc_a;                        // next instruction to cut out of the buffer
  wire [29:0] wa = pc_q[31:2];
  wire        p0 = pc_q[1];
  wire        b0 = wa[0];
  wire [28:0] h  = wa[29:1];
  wire [28:0] h1 = h + 29'd1;
  wire [28:0] h2 = h + 29'd2;
  wire [29:0] wa1 = b0 ? {h1, 1'b0} : {h, 1'b1};      // word after wa
  wire [29:0] wa2 = {h1, b0};
  wire [28:0] hb = b0 ? h1 : h, hb1 = b0 ? h2 : h1;   // even index of the words wa and wa2; h1 is that of wa1

  bent_t bt_e, bt_o;                         // entries of the even and the odd word
  logic [1:0] bh_e, bh_o;
  logic [BHTW-1:0] bix_e_q, bix_o_q;         // counter addresses that were read
  bent_t ent0, ent1;
  assign ent0 = b0 ? bt_o : bt_e;
  assign ent1 = b0 ? bt_e : bt_o;
  wire [1:0] ctr0 = b0 ? bh_o : bh_e, ctr1 = b0 ? bh_e : bh_o;
  wire [BHTW-1:0] bix0 = b0 ? bix_o_q : bix_e_q, bix1 = b0 ? bix_e_q : bix_o_q;
  logic [BTB_TAG-1:0] tag_e_q, tag_o_q;       // tags of the addresses that were read

  logic [59:0] ras [0:7];                    // {address, even index}
  logic [31:1] ras_top;
  logic [31:3] ras_te;
  logic [2:0]  fptr, xptr;
  logic [3:0]  fcnt, xcnt;
  (* keep = "true" *) wire ras_ok = (fcnt != 4'd0);
  function automatic logic tk(input logic [1:0] typ, input logic [1:0] ctr, input logic rok);
    tk = (typ == BT_JUMP) || (typ == BT_RET && rok) || (typ == BT_BRANCH && ctr[1]);
  endfunction
  // Does an entry predict a transfer? The block RAM outputs are late, so each bank decides in
  // two levels of logic: tag in two halves and kind (first), all of it with go (second).
  // Of the first word only the part from the start of the block counts.
  wire go;                                   // the block is taken and may be predicted in
  localparam int unsigned TH = BTB_TAG / 2;
  // keep: complete before the block RAM outputs arrive, so that hc_* is one level
  (* keep = "true" *) wire ps_e = b0 || !p0;
  (* keep = "true" *) wire ps_o = !b0 || !p0;
  (* keep = "true" *) wire ha_e = (bt_e.tag[TH-1:0] == tag_e_q[TH-1:0]);
  (* keep = "true" *) wire ha_o = (bt_o.tag[TH-1:0] == tag_o_q[TH-1:0]);
  (* keep = "true" *) wire hb_e = (bt_e.tag[BTB_TAG-1:TH] == tag_e_q[BTB_TAG-1:TH]);
  (* keep = "true" *) wire hb_o = (bt_o.tag[BTB_TAG-1:TH] == tag_o_q[BTB_TAG-1:TH]);
  (* keep = "true" *) wire hc_e = tk(bt_e.typ, bh_e, ras_ok) && (bt_e.hw || ps_e);
  (* keep = "true" *) wire hc_o = tk(bt_o.typ, bh_o, ras_ok) && (bt_o.hw || ps_o);
  (* keep = "true" *) wire ret_e = (bt_e.typ == BT_RET);
  (* keep = "true" *) wire ret_o = (bt_o.typ == BT_RET);
  (* keep = "true" *) wire tke = ha_e && hb_e && hc_e && go;
  (* keep = "true" *) wire tko = ha_o && hb_o && hc_o && go;
  wire tw0 = b0 ? tko : tke;
  wire tw1 = !tw0 && (b0 ? tke : tko);
  wire tkn = tke || tko;
  wire [1:0] klast = tw0 ? {1'b0, ent0.hw} : tw1 ? {1'b1, ent1.hw} : 2'd3;   // last halfword to use

  logic [3:0] hcnt;                          // halfwords in the buffer
  logic [2:0] tcnt;                          // targets in the list
  wire accept = blk_v && !rdr && !irdr && (hcnt <= 4'd4) && (tcnt <= 3'd3);
  assign go = accept && !nopred;

  // Next block. Without a prediction (correction, own correction, the same block again, next
  // 8 bytes) it follows from registers. A 2-bit select then chooses between that, the entry
  // of the even or odd word (the earlier word wins) and the return stack. Every address has
  // its own copy of the select.
  wire [31:1] cor   = rdr ? rdr_tgt : pc_a;
  wire        fix   = rdr || irdr;
  wire [28:0] n_ei  = fix ? evn(cor)  : accept ? hb1 : hb;
  wire [28:0] n_oi  = fix ? cor[31:3] : accept ? h1  : h;
  wire [31:1] n_pc  = fix ? cor : accept ? {wa2, 1'b0} : pc_q;
  function automatic logic [28:0] pick(input logic [1:0] sel, input logic [28:0] cn, ce, co, cr);
    unique case (sel)
      2'd0:    pick = cn;
      2'd1:    pick = ce;
      2'd2:    pick = co;
      default: pick = cr;
    endcase
  endfunction
  wire [1:0] sel_ei, sel_oi, sel_be, sel_bo, sel_pc;
  ss2w_nsel u_sel_ei (.te(tke), .to(tko), .odd(b0), .re(ret_e), .ro(ret_o), .sel(sel_ei));
  ss2w_nsel u_sel_oi (.te(tke), .to(tko), .odd(b0), .re(ret_e), .ro(ret_o), .sel(sel_oi));
  ss2w_nsel u_sel_be (.te(tke), .to(tko), .odd(b0), .re(ret_e), .ro(ret_o), .sel(sel_be));
  ss2w_nsel u_sel_bo (.te(tke), .to(tko), .odd(b0), .re(ret_e), .ro(ret_o), .sel(sel_bo));
  ss2w_nsel u_sel_pc (.te(tke), .to(tko), .odd(b0), .re(ret_e), .ro(ret_o), .sel(sel_pc));
  wire [28:0] ei = pick(sel_ei, n_ei, bt_e.te,        bt_o.te,        ras_te);
  wire [28:0] oi = pick(sel_oi, n_oi, bt_e.tgt[31:3], bt_o.tgt[31:3], ras_top[31:3]);
  wire [31:1] pc_n;                                    // the target, if one is predicted
  assign pc_n = {pick(sel_pc, n_pc[31:3], bt_e.tgt[31:3], bt_o.tgt[31:3], ras_top[31:3]),
                 (sel_pc == 2'd0) ? n_pc[2:1] : (sel_pc == 2'd1) ? bt_e.tgt[2:1] : (sel_pc == 2'd2) ? bt_o.tgt[2:1] : ras_top[2:1]};
  assign imem_addr_e = {ei, 3'b000};
  assign imem_addr_o = {oi, 3'b100};
  always_ff @(posedge clk) begin
    if (rst) begin
      pc_q <= RESET_PC[31:1]; blk_v <= 1'b0; nopred <= 1'b0;
    end else if (ce) begin
      blk_v <= 1'b1;
      if (fix || accept) nopred <= irdr && !rdr;
      pc_q  <= pc_n;
    end
  end

  // ---- predictor memories -------------------------------------------------------------
  logic [BHTW-1:0] ghist;
  // the history is mixed in before the selection, not behind it
  (* keep = "true" *) wire [BHTW-1:0] x_en = BHTW'(n_ei) ^ ghist, x_ee = BHTW'(bt_e.te) ^ ghist, x_eo = BHTW'(bt_o.te) ^ ghist, x_er = BHTW'(ras_te) ^ ghist;
  (* keep = "true" *) wire [BHTW-1:0] x_on = BHTW'(n_oi) ^ ghist, x_oe = BHTW'(bt_e.tgt[31:3]) ^ ghist, x_oo = BHTW'(bt_o.tgt[31:3]) ^ ghist, x_or = BHTW'(ras_top[31:3]) ^ ghist;
  wire [28:0] bix_ew = pick(sel_be, 29'(x_en), 29'(x_ee), 29'(x_eo), 29'(x_er));
  wire [28:0] bix_ow = pick(sel_bo, 29'(x_on), 29'(x_oe), 29'(x_oo), 29'(x_or));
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
  wire [31:1] t_end = t_pc + {30'd0, !t_comp};         // last halfword of the instruction
  wire        t_odd = t_end[2];
  wire [BTB_BITS-1:0] t_bix = t_end[3 +: BTB_BITS];
  bent_t t_ent;
  assign t_ent = '{typ: t_type, call: t_call, hw: t_end[1], tag: t_end[3 + BTB_BITS +: BTB_TAG], tgt: t_tgt, te: evn(t_tgt)};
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
      tag_e_q <= ei[BTB_BITS +: BTB_TAG];
      tag_o_q <= oi[BTB_BITS +: BTB_TAG];
    end
    if (rst) ghist <= '0;
    else if (bht_we) ghist <= {ghist[BHTW-2:0], t_taken};
  end

  // ==========================================================================
  // HB : halfwords, with the prediction that belongs to them; list of targets
  // ==========================================================================
  typedef struct packed {
    logic [15:0]     d;
    logic            sh;                    // bits 1:0 say: a 16-bit instruction, if one starts here
    logic            tk;                    // a taken transfer ends here
    logic [BHTW-1:0] bidx;
    logic [1:0]      ctr;
  } hent_t;
  hent_t       hb_m [0:7];
  logic [2:0]  hw_p, hr_p;                  // write and read position
  wire [31:0]  w0 = b0 ? imem_rdata_o : imem_rdata_e;
  wire [31:0]  w1 = b0 ? imem_rdata_e : imem_rdata_o;
  hent_t       bin [0:3];
  always_comb begin
    bin[0] = '{d: w0[15:0], sh: (w0[1:0] != 2'b11),  tk: tkn && klast == 2'd0, bidx: bix0, ctr: ctr0};
    bin[1] = '{d: w0[31:16], sh: (w0[17:16] != 2'b11), tk: tkn && klast == 2'd1, bidx: bix0, ctr: ctr0};
    bin[2] = '{d: w1[15:0], sh: (w1[1:0] != 2'b11),  tk: tkn && klast == 2'd2, bidx: bix1, ctr: ctr1};
    bin[3] = '{d: w1[31:16], sh: (w1[17:16] != 2'b11), tk: tkn && klast == 2'd3, bidx: bix1, ctr: ctr1};
  end
  wire [2:0] nb = accept ? {1'b0, klast} + 3'd1 - {2'b00, p0} : 3'd0;     // halfwords that go in
  logic [31:1] tl [0:3];
  logic [1:0]  tl_w, tl_r;
  wire  [31:1] tl0 = tl[tl_r], tl1 = tl[tl_r + 2'd1];

  // ==========================================================================
  // F2 : cut out up to two instructions
  // ==========================================================================
  // 16-bit codes of Zcb are not part of this core: they trap like every other code that
  // does not exist. An illegal 16-bit code goes on unexpanded, so that mtval shows it.
  function automatic logic zcb(input logic [15:0] r);
    zcb = (r[1:0] == 2'b00 && r[15:13] == 3'b100) || (r[1:0] == 2'b01 && r[15:10] == 6'b100111);
  endfunction
  hent_t r [0:3];
  always_comb for (int k = 0; k < 4; k++) r[k] = hb_m[hr_p + 3'(k)];

  wire        c0 = r[0].sh;
  logic [31:0] e0; logic e0c, e0i;
  three_sipp_esr_rvc u_rvc0 (.instr16(r[0].d), .instr32(e0), .is_compressed(e0c), .decomp_illegal(e0i));
  wire [31:0] i0 = c0 ? ((e0i || zcb(r[0].d)) ? {16'd0, r[0].d} : e0) : {r[1].d, r[0].d};
  hent_t      l0; assign l0 = c0 ? r[0] : r[1];       // its last halfword
  wire        have0 = c0 ? (hcnt != 4'd0) : (hcnt >= 4'd2);
  wire        bad0  = !c0 && r[0].tk && (hcnt != 4'd0);

  // the second one starts one or two halfwords later; both cases are prepared
  wire        c1a = r[1].sh, c1b = r[2].sh;
  wire        c1  = c0 ? c1a : c1b;
  logic [31:0] i1; logic ok1;
  hent_t      l1; assign l1 = c0 ? (c1a ? r[1] : r[2]) : (c1b ? r[2] : r[3]);
  generate if (RVC_PAIR) begin : g_pair
    logic [31:0] e1a, e1b; logic e1ac, e1ai, e1bc, e1bi;
    three_sipp_esr_rvc u_rvc1a (.instr16(r[1].d), .instr32(e1a), .is_compressed(e1ac), .decomp_illegal(e1ai));
    three_sipp_esr_rvc u_rvc1b (.instr16(r[2].d), .instr32(e1b), .is_compressed(e1bc), .decomp_illegal(e1bi));
    assign i1  = c0 ? (c1a ? ((e1ai || zcb(r[1].d)) ? {16'd0, r[1].d} : e1a) : {r[2].d, r[1].d})
                    : (c1b ? ((e1bi || zcb(r[2].d)) ? {16'd0, r[2].d} : e1b) : {r[3].d, r[2].d});
    assign ok1 = 1'b1;
  end else begin : g_nopair
    assign i1  = {r[3].d, r[2].d};
    assign ok1 = !c0 && !c1b;
  end endgenerate
  wire [2:0] len01 = 3'd2 + {2'b00, !c0} + {2'b00, !c1};
  wire       have1 = (hcnt >= {1'b0, len01}) && ok1;
  wire       bad1  = !c1 && (c0 ? r[1].tk : r[2].tk);

  // ---- queue: a ring of four ----------------------------------------------------------
  // What leaves is decided late, so it moves only the read positions. The entries are written
  // whenever there is room. Every position has a copy for the instruction and one for the rest.
  qent_t      ent [0:3];
  logic [1:0] e_w;                           // next entry to write
  (* keep = "true" *) logic [1:0] e_r0i, e_r0x, e_r1i, e_r1x;
  logic [2:0] cnt;
  wire push0 = !rdr && !irdr && have0 && !bad0 && (cnt <= 3'd3);
  wire push1 = push0 && have1 && !bad1 && (cnt <= 3'd2);
  always_comb begin
    q0 = ent[e_r0x]; q0.instr = ent[e_r0i].instr;
    q1 = ent[e_r1x]; q1.instr = ent[e_r1i].instr;
  end
  assign q0_valid = (cnt != 3'd0);
  assign q1_valid = (cnt >= 3'd2);
  // addresses: the second instruction follows the first, or is the target of it
  (* keep = "true" *) wire [31:1] pa1 = pc_a + 31'd1, pa2 = pc_a + 31'd2, pa3 = pc_a + 31'd3, pa4 = pc_a + 31'd4;
  (* keep = "true" *) wire [31:1] ta1 = tl0 + 31'd1, ta2 = tl0 + 31'd2;
  wire [31:1] pc1 = l0.tk ? tl0 : c0 ? pa1 : pa2;
  wire [31:1] pt1 = l0.tk ? tl1 : tl0;                 // predicted target of the second
  wire [31:1] pe1 = l0.tk ? (c1 ? ta1 : ta2) : (len01 == 3'd2) ? pa2 : (len01 == 3'd3) ? pa3 : pa4;
  assign f_pc = pc_a;
  qent_t n_i0, n_i1;
  always_comb begin
    n_i0 = '{instr: i0, pc: pc_a, comp: c0, ptaken: l0.tk, ptgt: tl0, bidx: l0.bidx, ctr: l0.ctr};
    n_i1 = '{instr: i1, pc: pc1,  comp: c1, ptaken: l1.tk, ptgt: pt1, bidx: l1.bidx, ctr: l1.ctr};
  end
  always_ff @(posedge clk) begin
    if (rst || rdr) begin
      cnt <= 3'd0; e_w <= 2'd0; e_r0i <= 2'd0; e_r0x <= 2'd0; e_r1i <= 2'd1; e_r1x <= 2'd1;
    end else if (ce) begin
      cnt   <= cnt + {2'b0, push0} + {2'b0, push1} - {1'b0, pop};
      e_w   <= e_w + {1'b0, push0} + {1'b0, push1};
      e_r0i <= e_r0i + pop; e_r0x <= e_r0x + pop; e_r1i <= e_r1i + pop; e_r1x <= e_r1x + pop;
    end
    if (ce) for (int i = 0; i < 4; i++)
      if (2'(i) == e_w) begin if (cnt <= 3'd3) ent[i] <= n_i0; end
      else if (2'(i) == e_w + 2'd1 && cnt <= 3'd2) ent[i] <= n_i1;
  end

  // ---- buffer and list pointers ----------------------------------------------------------
  wire [2:0] hpop = push1 ? len01 : push0 ? (c0 ? 3'd1 : 3'd2) : 3'd0;
  wire [1:0] tpop = {1'b0, push0 && l0.tk} + {1'b0, push1 && l1.tk};
  always_ff @(posedge clk) begin
    if (rst) begin
      hw_p <= '0; hr_p <= '0; hcnt <= '0; tl_w <= '0; tl_r <= '0; tcnt <= '0; irdr <= 1'b0; pc_a <= RESET_PC[31:1];
    end else if (ce) begin
      irdr <= bad0 && !fix && (cnt <= 3'd3);
      if (fix) begin
        hw_p <= '0; hr_p <= '0; hcnt <= '0; tl_w <= '0; tl_r <= '0; tcnt <= '0; pc_a <= cor;
      end else begin
        hw_p <= hw_p + nb; hr_p <= hr_p + hpop; hcnt <= hcnt + {1'b0, nb} - {1'b0, hpop};
        if (accept && tkn) tl_w <= tl_w + 2'd1;
        tl_r <= tl_r + tpop; tcnt <= tcnt + {2'b00, accept && tkn} - {1'b0, tpop};
        if (push1)      pc_a <= l1.tk ? pt1 : pe1;
        else if (push0) pc_a <= pc1;
      end
    end
    // Position j takes halfword j - hw_p + p0 of the block. There is room for a whole block, so
    // what lies behind a predicted transfer is written too and overwritten by the next block.
    if (ce && accept) begin
      for (int j = 0; j < 8; j++) begin
        automatic logic [2:0] o = 3'(j) - hw_p;
        automatic logic [3:0] s = {1'b0, o} + {3'b000, p0};
        if (s <= 4'd3) hb_m[j] <= bin[s[1:0]];
      end
      tl[tl_w] <= pc_n;
    end
  end

  // ---- return stack ----------------------------------------------------------------------
  // F1 pushes and pops as it predicts; execute keeps the pointer of the instructions that
  // really ran and writes their return addresses too. A correction restores the pointer.
  wire f_push = accept && ((tw0 && ent0.call) || (tw1 && ent1.call));
  wire f_pop  = accept && ((tw0 && ent0.typ == BT_RET) || (tw1 && ent1.typ == BT_RET)) && !f_push;
  // the halfword after the call
  wire [31:1] f_link = (klast == 2'd0) ? {wa, 1'b1} : (klast == 2'd1) ? {wa1, 1'b0} : (klast == 2'd2) ? {wa1, 1'b1} : {wa2, 1'b0};
  wire [31:3] f_le   = (klast == 2'd0) ? hb : (klast == 2'd3) ? hb1 : h1;
  logic      xnz;                            // xcnt is not 0
  wire [2:0] fbelow = fptr - 3'd2;
  wire       xpop_ok = x_pop && !x_push && xnz;
  wire [2:0] xptr_n  = x_push ? xptr + 3'd1 : xpop_ok ? xptr - 3'd1 : xptr;
  wire [3:0] xcnt_n  = x_push ? ((xcnt != 4'd8) ? xcnt + 4'd1 : xcnt) : xpop_ok ? xcnt - 4'd1 : xcnt;
  wire [2:0] xtop    = (x_pop && xnz) ? xptr - 3'd2 : xptr - 3'd1;       // read when x_push = 0
  always_ff @(posedge clk) begin
    if (ce && f_push) ras[fptr] <= {f_link, f_le};
    if (ce && x_push) ras[xptr] <= {x_link, evn(x_link)};
    if (rst) begin
      fptr <= '0; fcnt <= '0; xptr <= '0; xcnt <= '0; xnz <= 1'b0; ras_top <= '0; ras_te <= '0;
    end else if (ce) begin
      xptr <= xptr_n; xcnt <= xcnt_n; xnz <= (xcnt_n != 4'd0);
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

// Source of the next fetch address: 0 no prediction, 1 entry of the even word, 2 entry of the
// odd word, 3 return stack. A module, so that synthesis does not merge the copies again.
(* keep_hierarchy = "yes" *)
module ss2w_nsel (
  input  logic te, to, odd, re, ro,
  output logic [1:0] sel
);
  assign sel = (te && !(odd && to)) ? (re ? 2'd3 : 2'd1) : to ? (ro ? 2'd3 : 2'd2) : 2'd0;
endmodule
