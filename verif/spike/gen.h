// Random programs. Straight code, branches, loops, calls, self-modified code, divides and atomics behind
// misaligned accesses, CSR accesses, traps, interrupt windows, MRET.
// x1..x4, x8, x9 are kept for addresses and counters, x30, x31 for the trap handler.
#pragma once
#include <cstdint>
#include <cstdlib>
#include <random>
#include <vector>
typedef uint32_t u32; typedef int32_t s32;
struct Feat { bool a = 1, zb = 1, zicond = 1, zcb = 1, csr = 1, u = 0, pmp = 0, vec = 0, simt = 0; unsigned skip = 0; /* bit n: illegal() does not use its case n */ std::vector<u32> rcsr, wcsr; };
struct Gen {
  std::mt19937 g; uint8_t *m; u32 pc = 0; const Feat &F; bool um = false; int npmp = 8;
  Gen(u32 s, uint8_t *mm, const Feat &f) : g(s), m(mm), F(f) {}
  u32 R(u32 n) { return g() % n; }
  void h(u32 v) { m[pc] = v; m[pc + 1] = v >> 8; pc += 2; }
  void w(u32 v) { h(v & 65535); h(v >> 16); }
  u32 rd() { u32 r; do r = R(4) ? 5 + R(14) : R(30); while (r == 1 || r == 2 || r == 3 || r == 4 || r == 8 || r == 9); return r; }
  u32 rs() { return R(3) ? 5 + R(14) : R(32); }
  static u32 I(s32 im, u32 a, u32 f, u32 d, u32 o) { return (u32)im << 20 | a << 15 | f << 12 | d << 7 | o; }
  static u32 Bt(s32 o, u32 a, u32 b, u32 f) { u32 u = o; return ((u >> 12) & 1) << 31 | ((u >> 5) & 63) << 25 | b << 20 | a << 15 | f << 12 | ((u >> 1) & 15) << 8 | ((u >> 11) & 1) << 7 | 0x63; }
  static u32 Jt(s32 o, u32 d) { u32 u = o; return ((u >> 20) & 1) << 31 | ((u >> 1) & 0x3ff) << 21 | ((u >> 11) & 1) << 20 | ((u >> 12) & 255) << 12 | d << 7 | 0x6f; }
  static u32 Sw(s32 im, u32 r2, u32 a, u32 f) { u32 u = im; return ((u >> 5) & 127) << 25 | r2 << 20 | a << 15 | f << 12 | (u & 31) << 7 | 0x23; }
  static u32 Cs(u32 c, u32 f, u32 r1, u32 d) { return c << 20 | r1 << 15 | f << 12 | d << 7 | 0x73; }
  void li(u32 r, u32 v) { w(((v + 0x800) & ~0xfffu) | r << 7 | 0x37); w(I((s32)(v << 20) >> 20, r, 0, r, 0x13)); }
  void c16(u32 v) { h(v); h(1); }                       // a compressed instruction that may trap: the handler skips 4 bytes
  // Encodings that do not exist in RV32IMAC_Zicsr_Zifencei: each must trap and change nothing.
  // 32-bit: wrong function fields of every major opcode; 16-bit: reserved codes, RV64 and floating-point codes.
  void illegal() { static const u32 sysb[] = {0x73, 0x00100073, 0x30200073, 0x10500073};
    u32 sel = R(22); if (F.skip >> sel & 1) { w(0xffffffff); return; }
    switch (sel) {
    case 0: { static const u32 f7s[] = {2, 3, 0x10, 0x40, 0x21, 0x7f, 0x41, 0x05}; w(f7s[R(8)] << 25 | rs() << 20 | rs() << 15 | R(8) << 12 | rd() << 7 | 0x33); break; }
    case 1: { static const u32 f3s[] = {1, 2, 3, 4, 6, 7}; w(0x20u << 25 | rs() << 20 | rs() << 15 | f3s[R(6)] << 12 | rd() << 7 | 0x33); break; }
    case 2: { static const u32 f7s[] = {1, 0x20, 0x30, 0x7f, 0x10, 0x30, 0x7f, 1}; u32 k = R(8); w(f7s[k] << 25 | R(32) << 20 | rs() << 15 | (k < 4 ? 1 : 5) << 12 | rd() << 7 | 0x13); break; }
    case 3: { static const u32 f3s[] = {3, 6, 7}; w(I(R(64), R(4) ? 8 : 9, f3s[R(3)], rd(), 3)); break; }
    case 4: w(Sw(R(64), rs(), R(4) ? 8 : 9, 3 + R(5))); break;
    case 5: w(Bt(8 + 4 * R(3), rs(), rs(), 2 + R(2))); break;
    case 6: w(I(R(64), R(2) ? 1 : rs(), 1 + R(7), rd(), 0x67)); break;
    case 7: { u32 v = sysb[R(4)]; if (R(2)) v |= (1 + R(31)) << 7; else v |= (1 + R(31)) << 15; w(v); break; }
    case 8: { static const u32 f12[] = {0x002, 0x102, 0x7b2, 0x702, 0x106, 0x305, 0x003, 0x301, 0x120, 0xfff}; w(f12[R(10)] << 20 | 0x73); break; }
    case 9: { static const u32 f3s[] = {0, 1, 3, 4, 7}; static const u32 f5[] = {1, 0, 4, 2, 3}; u32 f = f5[R(5)]; w(f << 27 | (f == 2 ? 0 : rs()) << 20 | 8 << 15 | f3s[R(5)] << 12 | rd() << 7 | 0x2f); break; }
    case 10: { static const u32 f5[] = {5, 6, 7, 9, 13, 31, 17, 10}; w(f5[R(8)] << 27 | R(4) << 25 | rs() << 20 | 8 << 15 | 2 << 12 | rd() << 7 | 0x2f); break; }
    case 11: w(2u << 27 | (1 + R(31)) << 20 | 8 << 15 | 2 << 12 | rd() << 7 | 0x2f); break;                        // LR with rs2
    case 12: w(I(R(4096), rs(), 2 + R(6), rd(), 0x0f)); break;
    case 13: w(Cs(R(2) ? 0x340 : 0x300, 4, rs(), rd())); break;
    case 14: { static const u32 ro[] = {0xF11, 0xF12, 0xF13, 0xF14, 0xF15, 0xC00, 0xC02, 0xC80, 0xC82}; u32 k = R(3); w(Cs(ro[R(9)], k == 0 ? 1 : 1 + R(3) + 4 * R(2), k == 0 ? rs() : 1 + R(31), rd())); break; }
    case 15: c16((1 + R(7)) << 2); break;                                                  // c.addi4spn, immediate 0
    case 16: c16((1 + 2 * R(4)) << 13 | R(2048) << 2 | (R(2) ? 2 : 0)); break;             // floating-point loads and stores
    case 17: { u32 r = 1 + R(31); if (r == 2) r = 5; c16(R(2) ? 0x6101 : 0x6001 | r << 7); break; }   // c.addi16sp, c.lui: immediate 0
    case 18: c16(0x1002 | (5 + R(14)) << 7 | R(32) << 2); break;                           // c.slli, shift amount 32..63
    case 19: c16(0x9001 | R(2) << 10 | (2 + R(6)) << 7 | R(32) << 2); break;               // c.srli, c.srai, shift amount 32..63
    case 20: c16(R(2) ? 0x8002 : 0x4002 | R(2) << 12 | R(32) << 2); break;                 // c.jr x0, c.lwsp to x0
    case 21: c16(0x9C01 | (2 + R(6)) << 7 | R(2) << 5 | R(8) << 2); break;                 // c.subw, c.addw
    } }
  // an instruction of the kinds that go alone or wait, for the places where an interrupt arrives
  void special() { switch (R(7)) { case 0: divide(); break; case 1: if (F.a) { static const u32 f5[] = {1, 0, 4, 12, 8, 16, 20, 24, 28, 2, 3}; u32 f = f5[R(11)]; w(f << 27 | (f == 2 ? 0 : rs()) << 20 | 8 << 15 | 2 << 12 | rd() << 7 | 0x2f); } break;
    case 2: w(I(R(64), R(4) ? 8 : 9, 2, rd(), 3)); break; case 3: w(0x00100073); break; case 4: illegal(); break; case 5: w(Sw(R(64), rs(), R(4) ? 8 : 9, 2)); break; default: simple(); } }
  // a pointer that was just computed is the base of the next load, store or atomic
  void ptr() { u32 t = 10 + R(6), k = R(4), im = R(2) << 5 | R(8) << 10 | R(2) << 6;
    if (k == 0) w(I(4 * R(16), 8, 0, t, 0x13)); else if (k == 1) h(0x8002 | t << 7 | 8 << 2); else if (k == 2) w(8 << 15 | t << 7 | 0x33); else w(I(R(8), 9, 0, t, 0x13));
    if (R(3) == 0) w(I(R(64), 8, 2, 5 + R(3), 3));
    switch (R(6)) {
    case 0: { static const u32 f3s[] = {0, 1, 2, 2, 4, 5}; w(I(R(32), t, f3s[R(6)], rd(), 3)); break; }
    case 1: w(Sw(R(32), rs(), t, R(3))); break;
    case 2: h(2 << 13 | im | (t - 8) << 7 | (2 + R(6)) << 2); break;
    case 3: h(6 << 13 | im | (t - 8) << 7 | R(8) << 2); break;
    default: if (F.a) { static const u32 f5[] = {1, 0, 4, 12, 8, 16, 20, 24, 28, 2, 3}; u32 f = f5[R(11)]; w(f << 27 | (f == 2 ? 0 : rs()) << 20 | t << 15 | 2 << 12 | rd() << 7 | 0x2f); } break;
    } }
  // A value that was just produced is used at once by one of the units. Producer: ALU, load, product,
  // CSR read, divide or atomic; then 0 to 4 instructions that leave it alone; consumer: base of a load,
  // store or atomic (32-bit and 16-bit forms), JALR target, branch operand, multiply or divide operand,
  // store data, ALU operand, CSR or atomic source. x7 holds the value first, t gets it from the producer.
  void filler(u32 t) { u32 d = 5 + R(2);
    switch (R(7)) { case 0: w(I(R(4096), rs(), 0, d, 0x13)); break; case 1: h(1 | d << 7 | (1 + R(31)) << 2); break; case 2: w(I(4 * R(16), 8, 2, d, 3)); break;
      case 3: w(1u << 25 | rs() << 20 | rs() << 15 | R(4) << 12 | d << 7 | 0x33); break; case 4: w(rs() << 20 | t << 15 | 4 << 12 | d << 7 | 0x33); break;
      case 5: w(Sw(4 * R(16) + 64, rs(), 8, 2)); break; default: w(t << 20 | rs() << 15 | d << 7 | 0x33); break; } }
  void chain() { u32 t = 10 + R(6), cons = R(16), prod = R(8); bool code = cons == 5 || cons == 6; u32 fix = 0, o = 4 * R(8);
    if (code) { fix = pc; w(0x17 | 7 << 7); w(0); } else if (R(2)) h(0x8002 | 7 << 7 | 8 << 2); else w(I(0, 8, 0, 7, 0x13));
    if (R(2)) filler(7);                                           // the producer as first or second of a pair
    switch (prod) {
    case 0: w(I(0, 7, 0, t, 0x13)); break;
    case 1: h(0x8002 | t << 7 | 7 << 2); break;
    case 2: w(Sw(o, 7, 8, 2)); if (R(2)) w(I(o, 8, 2, t, 3)); else h(2 << 13 | ((o >> 3) & 7) << 10 | ((o >> 2) & 1) << 6 | (t - 8) << 2); break;
    case 3: w(I(1, 0, 0, 5, 0x13)); w(1u << 25 | 5 << 20 | 7 << 15 | t << 7 | 0x33); break;
    case 4: w(Cs(0x340, 1, 7, 6)); w(Cs(0x340, 1, 6, t)); break;
    case 5: w(I(1, 0, 0, 5, 0x13)); w(1u << 25 | 5 << 20 | 7 << 15 | 5 << 12 | t << 7 | 0x33); break;
    case 6: if (F.a) { w(Sw(0, 7, 8, 2)); w((R(2) ? 8u : 2u) << 27 | 8 << 15 | 2 << 12 | t << 7 | 0x2f); } else w(I(0, 7, 0, t, 0x13)); break;
    default: w(7 << 20 | 0 << 15 | t << 7 | 0x33); break;
    }
    u32 n = R(8); n = n < 3 ? 0 : n < 5 ? 1 : n - 3; for (u32 i = 0; i < n; i++) filler(t);
    u32 im = R(2) << 5 | R(8) << 10 | R(2) << 6;
    switch (cons) {
    case 0: { static const u32 f3s[] = {0, 1, 2, 2, 4, 5}; w(I(R(32), t, f3s[R(6)], rd(), 3)); break; }
    case 1: w(Sw(R(32), rs(), t, R(3))); break;
    case 2: h(2 << 13 | im | (t - 8) << 7 | (2 + R(6)) << 2); break;
    case 3: h(6 << 13 | im | (t - 8) << 7 | R(8) << 2); break;
    case 4: if (F.a) { static const u32 f5[] = {1, 0, 4, 12, 8, 16, 20, 24, 28, 2, 3}; u32 f = f5[R(11)]; w(f << 27 | (f == 2 ? 0 : rs()) << 20 | t << 15 | 2 << 12 | rd() << 7 | 0x2f); } break;
    case 5: case 6: { u32 j = 4 * R(4), k = R(3); if (k == 0) { h(0x8002 | t << 7); j = 0; } else w(I(j, t, 0, k == 1 ? 0 : 6, 0x67));
        u32 skip = R(3); for (u32 i = 0; i < skip; i++) w(0xffffffff); u32 e = pc; pc = fix + 4; w(I((s32)(e - j - fix), 7, 0, 7, 0x13)); pc = e; break; }
    case 7: { static const u32 f[] = {0, 1, 4, 5, 6, 7}; u32 a = t, b = rs(); if (R(2)) { a = b; b = t; } w(Bt(8, a, b, f[R(6)])); w(I(1, 5, 0, 5, 0x13)); break; }
    case 8: { u32 u = 4; h(1 | (6 + R(2)) << 13 | ((u >> 8) & 1) << 12 | ((u >> 3) & 3) << 10 | (t - 8) << 7 | ((u >> 6) & 3) << 5 | ((u >> 1) & 3) << 3 | ((u >> 5) & 1) << 2); h(1 | 5 << 7 | 1 << 2); break; }
    case 9: { u32 a = t, b = rs(); if (R(2)) { a = b; b = t; } w(1u << 25 | b << 20 | a << 15 | R(4) << 12 | rd() << 7 | 0x33); break; }
    case 10: if (R(3)) w(Sw(R(64), t, R(4) ? 8 : 9, R(3))); else h(6 << 13 | im | (t - 8) << 2); break;
    case 11: { u32 a = t, b = rs(); if (R(2)) { a = b; b = t; } if (R(3)) w((R(4) ? 0u : 0x20u) << 25 | b << 20 | a << 15 | (R(4) ? R(8) : 5 * R(2)) << 12 | rd() << 7 | 0x33); else h(0x9002 | (5 + R(14) == 8 ? 5 : 6) << 7 | t << 2); break; }
    case 12: { u32 a = t, b = rs(); if (R(2)) { a = b; b = t; } w(1u << 25 | b << 20 | a << 15 | (4 + R(4)) << 12 | rd() << 7 | 0x33); break; }
    case 13: w(Cs(0x343, 1 + R(3), t, rd())); break;
    case 14: if (F.a) { static const u32 f5[] = {1, 0, 4, 12, 8, 16, 20, 24, 28, 3}; w(f5[R(10)] << 27 | t << 20 | 8 << 15 | 2 << 12 | rd() << 7 | 0x2f); } break;
    default: w(I(R(4096), t, R(2) ? 0 : 4, rd(), 0x13)); break;
    } }
  void simple() {
    if (R(20) == 0) { illegal(); return; }
    if (R(10) == 0) { chain(); return; }
    if (R(16) == 0) { ptr(); return; }
    switch (R(22)) {
    case 0: case 1: case 2: { static const u32 f7s[] = {0, 0x20, 1, 1, 1}; u32 f7 = f7s[R(5)], f3 = f7 == 0x20 ? (R(2) ? 0 : 5) : R(8); w(f7 << 25 | rs() << 20 | rs() << 15 | f3 << 12 | rd() << 7 | 0x33); break; }
    case 3: { static const u32 f7s[] = {5, 5, 0x10, 0x30, 0x14, 0x24, 0x34, 7, 4, 0x20, 0x20, 0x20}; w(f7s[R(12)] << 25 | rs() << 20 | rs() << 15 | R(8) << 12 | rd() << 7 | 0x33); break; }   // Zb*, Zicond and undefined ones
    case 4: case 5: { static const u32 f3s[] = {0, 2, 3, 4, 6, 7}; w(I(R(4096), rs(), f3s[R(6)], rd(), 0x13)); break; }
    case 6: { static const u32 a[] = {0, 0x20, 0x30, 0x14, 0x24, 0x34, 5}; u32 k = R(7), sh = k == 2 && R(2) ? R(6) : k == 3 && R(2) ? 7 : k == 5 && R(3) == 0 ? 24 : R(32); w(a[k] << 25 | sh << 20 | rs() << 15 | (R(2) ? 1 : 5) << 12 | rd() << 7 | 0x13); break; }
    case 7: case 8: case 9: { static const u32 f3s[] = {0, 1, 2, 2, 4, 5}; w(I(R(64), R(4) ? 8 : 9, f3s[R(6)], rd(), 3)); break; }
    case 10: case 11: w(Sw(R(64), rs(), R(4) ? 8 : 9, R(3))); break;
    case 12: if (F.a) { static const u32 f5[] = {1, 0, 4, 12, 8, 16, 20, 24, 28, 2, 3, 3}; u32 f = f5[R(12)]; w(f << 27 | R(4) << 25 | (f == 2 ? 0 : rs()) << 20 | (R(5) ? 8 : 9) << 15 | 2 << 12 | rd() << 7 | 0x2f); } break;
    case 13: w((g() & ~0xfffu) | rd() << 7 | (R(2) ? 0x37 : 0x17)); break;
    case 14: { u32 r = rd(); if (!r) r = 5; h(1 | r << 7 | R(2) << 14 | R(32) << 2 | R(2) << 12); break; }
    case 15: { u32 r = rd(), q = 5 + R(14); if (!r) r = 6; h(2 | 4 << 13 | R(2) << 12 | r << 7 | q << 2); break; }
    case 16: { u32 r = 2 + R(6); h(1 | 4 << 13 | 3 << 10 | r << 7 | R(4) << 5 | (2 + R(6)) << 2); break; }
    case 17: { u32 k = R(4), im = (R(2) << 5) | (R(8) << 10) | (R(2) << 6); if (k == 0) c16(0 | 2 << 13 | im | (2 + R(6)) << 2); else if (k == 1) c16(0 | 6 << 13 | im | R(8) << 2); else if (k == 2) c16(2 | 2 << 13 | (10 + R(6)) << 7 | (R(32) << 2 & 0x7c) | R(2) << 12); else c16(2 | 6 << 13 | R(64) << 7 | rs() << 2); break; }
    case 18: { u32 r = 2 + R(6); h(1 | 4 << 13 | R(3) << 10 | r << 7 | (1 + R(31)) << 2); break; }
    case 19: { u32 q = R(3) ? 5 + R(13) : 0; if (q == 8 || q == 9) q += 2; h(2 | q << 7 | R(32) << 2); break; }                       // c.slli, hints
    case 20: if (F.zcb) { u32 k = R(6), r = 2 + R(6), q = R(8), im = R(4) << 5;                          // Zcb
        if (k == 0) c16(0x8000 | im | r << 2); else if (k == 1) c16(0x8400 | im | r << 2); else if (k == 2) c16(0x8800 | im | q << 2);
        else if (k == 3) c16(0x8C00 | (im & 0x20) | q << 2); else if (k == 4) c16(0x9C41 | r << 7 | q << 2); else c16(0x9C61 | r << 7 | R(8) << 2); } break;
    case 21: { u32 k = R(8); if (k == 0) c16(0x9002); else if (k == 1) c16(0); else if (k == 2) w(0xffffffff); else if (k == 3) w(R(2) ? 0x0000100f : 0x0ff0000f); else if (k == 4) w(0x73); else if (k == 5) w(0x00100073); else if (k == 6) w(g() | 3); else w(I(R(4096), rs(), 3 + 3 * R(2), rd(), 3)); if (k == 6) fixrandom(); break; }
    }
  }
  // a random word must not write a register that is kept or jump away
  void fixrandom() { u32 a = pc - 4; u32 op[] = {0x5B, 0x1B, 0x3B, 0x43, 0x47, 0x4B, 0x4F, 0x53, 0x5F, 0x5B, 0x1B, 0x3B, 0x1F, 0x3F, 0x5F, 0x7F}; m[a] = op[R(16)] | (m[a] & 0x80); }
  void divide() { u32 a = rs(), b = rs(); switch (R(6)) { case 0: case 1: b = 0; break; case 2: a = 0; break; case 3: b = a; break; default: break; } w(1u << 25 | b << 20 | a << 15 | (4 + R(4)) << 12 | rd() << 7 | 0x33); }
  void divmix() { u32 k = R(6); if (R(2)) h(1); if (k < 3 && F.a) { static const u32 f5[] = {1, 0, 4, 12, 8, 16, 20, 24, 28, 2, 3}; u32 f = f5[R(11)]; w(f << 27 | (f == 2 ? 0 : rs()) << 20 | 8 << 15 | 2 << 12 | (R(2) ? 0 : rd()) << 7 | 0x2f); }
    else if (k == 3) w(I(4 * R(12) + 1 + R(3), 8, 2, rd(), 3)); else if (k == 4) w(Sw(4 * R(12) + 1 + R(3), rs(), 8, 2)); else h(1);
    divide(); if (R(4) == 0) simple(); divide(); if (R(3) == 0) divide(); }
  void lrsc() { if (!F.a) return; u32 a = R(6) ? 8 : 9; w(2u << 27 | a << 15 | 2 << 12 | rd() << 7 | 0x2f); u32 n = R(4) ? R(3) : 0; for (u32 i = 0; i < n; i++) simple(); w(3u << 27 | rs() << 20 | (R(8) ? a : 9) << 15 | 2 << 12 | rd() << 7 | 0x2f); }
  void branch() { u32 at = pc; bool c = R(3) == 0; if (c) h(0); else w(0); u32 n = R(6); for (u32 i = 0; i < n; i++) simple(); s32 o = pc - at; u32 save = pc; pc = at; static const u32 f[] = {0, 1, 4, 5, 6, 7};
    if (c) { u32 u = o; h(1 | (6 + R(2)) << 13 | ((u >> 8) & 1) << 12 | ((u >> 3) & 3) << 10 | (2 + R(6)) << 7 | ((u >> 6) & 3) << 5 | ((u >> 1) & 3) << 3 | ((u >> 5) & 1) << 2); } else w(Bt(o, rs(), rs(), f[R(6)])); pc = save; }
  void loop() { w(I(1 + R(9), 0, 0, 4, 0x13)); if (R(2)) h(1); u32 top = pc, n = 1 + R(6); for (u32 i = 0; i < n; i++) simple(); w(I(-1, 4, 0, 4, 0x13)); w(Bt((s32)top - (s32)pc, 4, 0, 1)); }
  void call() { u32 a = pc; w(0); u32 b = pc; w(0); u32 f = pc, n = R(4); for (u32 i = 0; i < n; i++) simple(); if (R(2)) h(0x8082); else w(0x00008067); u32 e = pc; pc = a; w(Jt(f - a, 1)); pc = b; w(Jt(e - b, 0)); pc = e; }
  void indirect() { u32 a = pc; w(0x17 | 3 << 7); w(0); u32 n = R(3); for (u32 i = 0; i < n; i++) simple(); u32 s = pc; pc = a + 4; w(I(s - a, 3, 0, R(2) ? 1 : 0, 0x67)); pc = s; }
  void selfmod() { if (pc & 2) h(1); u32 a = pc; w(0x17 | 3 << 7); u32 ni = I(R(2048), 5 + R(14), 0, rd(), 0x13); li(4, ni); u32 s = pc; w(0); w(0x100f); u32 t = pc; w(R(2) ? Bt(8, 0, 0, 0) : I(1, 5, 0, 5, 0x13)); w(I(1, 6, 0, 6, 0x13)); u32 e = pc; pc = s; w(Sw(t - a, 4, 3, 2)); pc = e; }
  void csr_any() { if (!F.csr) return;
    u32 k = R(10), f = 1 + R(3) + 4 * R(2);
    if (k < 4 || um) w(Cs(F.rcsr[R(F.rcsr.size())], 2, 0, rd()));                          // read
    else if (k < 7) w(Cs(F.wcsr[R(F.wcsr.size())], f, rs(), rd()));                         // write
    else if (k == 7) w(Cs(0x304, 1 + R(3), rs(), rd()));                                    // mie
    else if (k == 8) { u32 b = R(2) ? 8 : (R(2) << 3 | R(2) << 7 | R(4) << 11 | (R(4) == 0) << 17 | (R(4) == 0) << 21); li(5, b); w(Cs(0x300, 1 + R(3), 5, rd())); }
    else w(Cs(R(4096), 2, 0, rd()), true); }
  void w(u32 v, bool) { u32 a = v >> 20; for (u32 x : F.rcsr) if (x == a) { w(v); return; } w(Cs(0x340, 2, 0, 5)); }
  void li_pc(u32 r, u32 at) { w((at & 0) | r << 7 | 0x17); u32 base = pc - 4; w(I((s32)(at - base), r, 0, r, 0x13)); }   // within 2 KB
  // a new trap vector (direct or vectored) while interrupts are open or about to be opened
  void newvec() { static const u32 v[] = {0x1C000, 0x1D000, 0x1D001, 0x1D001}; li(5, v[R(4)]); bool b = R(2); if (b) w(Cs(0x300, 6, 8, 0)); w(Cs(0x305, 1, 5, R(2) ? 0 : 6)); if (R(3) == 0) simple(); if (!b) w(Cs(0x300, 6, 8, 0)); }
  void window() { if (F.vec && R(3) == 0) { newvec(); return; } w(Cs(0x300, 7, 8, 0)); if (R(2)) special(); u32 k = R(3); if (k == 2) { li(5, 0x888); w(Cs(0x304, 3, 5, 6)); w(Cs(0x300, 6, 8, 0)); w(Cs(0x304, 2, 5, 0)); } else w(Cs(0x300, 6, 8, 0)); if (R(3) == 0) simple(); else if (R(2)) special(); w(Cs(0x300, 7, 8, 0)); if (R(2)) w(Cs(0x300, 6, 8, 0)); }   // interrupts open for 1 or 2 instructions, by mstatus or mie
  void xret() {   // mret to a point a few instructions ahead, to M or (with U) to a user section that ends in ECALL
    bool u = F.u && R(4); u32 a = pc, room = 14 * 4, oddb = R(2); pc += room; u32 body0 = pc; if (oddb) h(1); u32 body = pc; (void)body0;
    um = u; u32 n = 1 + R(u ? 12 : 3); for (u32 i = 0; i < n; i++) { if (u) { u32 k = R(12); if (k < 7) simple(); else if (k < 9) branch(); else if (k == 9) csr_any(); else if (k == 10) loop(); else w(R(2) ? 0x10500073 : R(2) ? 0x30200073 : 0x100f); } else simple(); } um = false;
    if (u) w(0x73); u32 e = pc; pc = a;
    w(Cs(0x300, 7, 8, 0));   // no interrupt between writing mepc and MRET: it would return to the MRET itself
    li_pc(6, e); w(Cs(0x340, 1, 6, 0)); li_pc(6, body); w(Cs(0x341, 1, 6, 0)); li(5, 0x1800); w(Cs(0x300, u ? 3 : 2, 5, 0)); w(I(0x80, 0, 0, 5, 0x13)); w(Cs(0x300, R(4) ? 2 : 3, 5, 0)); w(0x30200073); pc = e; }
  // Eight bytes of code that change between two layouts on every pass of a loop, each time followed by
  // FENCE.I: 16-bit and 32-bit jumps and branches at every halfword take the place of plain instructions
  // and of each other, so the predictor holds entries of instructions that are no longer there.
  static u32 cj(s32 o) { u32 u = o; return 1 | 5 << 13 | ((u >> 11) & 1) << 12 | ((u >> 4) & 1) << 11 | ((u >> 8) & 3) << 9 | ((u >> 10) & 1) << 8 | ((u >> 6) & 1) << 7 | ((u >> 7) & 1) << 6 | ((u >> 1) & 7) << 3 | ((u >> 5) & 1) << 2; }
  static void layout(u32 v, u32 *x) { const u32 ad = 0x00128293, na = 0x0285, np = 1; u32 q[4]; u32 b;
    switch (v) {
    case 0: q[0] = cj(8); q[1] = np; q[2] = np; q[3] = na; break;
    case 1: b = Jt(4, 0); q[0] = ad & 65535; q[1] = ad >> 16; q[2] = b & 65535; q[3] = b >> 16; break;
    case 2: b = Bt(6, 0, 0, 0); q[0] = np; q[1] = b & 65535; q[2] = b >> 16; q[3] = np; break;
    case 3: q[0] = ad & 65535; q[1] = ad >> 16; q[2] = cj(4); q[3] = na; break;
    case 4: q[0] = na; q[1] = cj(6); q[2] = ad & 65535; q[3] = ad >> 16; break;
    case 5: b = Bt(8, 0, 0, 0); q[0] = b & 65535; q[1] = b >> 16; q[2] = ad & 65535; q[3] = ad >> 16; break;
    case 6: q[0] = q[1] = q[2] = q[3] = na; break;
    case 7: q[0] = q[2] = ad & 65535; q[1] = q[3] = ad >> 16; break;
    case 8: q[0] = na; q[1] = ad & 65535; q[2] = ad >> 16; q[3] = cj(2); break;
    default: b = Bt(4, 0, 0, 0); q[0] = np; q[1] = na; q[2] = b & 65535; q[3] = b >> 16; break;
    }
    x[0] = q[0] | q[1] << 16; x[1] = q[2] | q[3] << 16; }
  void morph() { u32 va = R(10), vb = R(10), A[2], B[2], C[2]; layout(va, A); layout(vb, B); layout(6 + R(2), C);
    li(4, 2 + R(6)); u32 top = pc; w(0x17 | 3 << 7); w(I(1, 4, 7, 5, 0x13)); u32 bq = pc; w(0);
    li(6, A[0]); li(7, A[1]); u32 jq = pc; w(0); u32 els = pc; li(6, B[0]); li(7, B[1]);
    u32 join = pc, s0 = pc; w(0); w(0); w(0x100f); if (R(2)) h(1);
    u32 L = pc; w(C[0]); w(C[1]); if (R(2)) simple(); w(I(-1, 4, 0, 4, 0x13)); w(Bt((s32)top - (s32)pc, 4, 0, 1)); u32 e = pc;
    pc = bq; w(Bt(els - bq, 5, 0, 0)); pc = jq; w(Jt(join - jq, 0)); pc = s0; w(Sw(L - top, 6, 3, 2)); w(Sw(L - top + 4, 7, 3, 2)); pc = e; }
  // a function that lies in front of its call: the return lands in ordinary code, not on a jump.
  // Called by JAL, C.JAL, JALR or C.JALR.
  void call2() { u32 j = pc; w(0); u32 f = pc, n = R(4); for (u32 i = 0; i < n; i++) simple(); if (R(2)) h(0x8082); else w(0x00008067);
    u32 over = pc; pc = j; w(Jt(over - j, 0)); pc = over; n = R(3); for (u32 i = 0; i < n; i++) simple();
    u32 k = R(6); s32 o = (s32)f - (s32)pc;
    if (k < 2) w(Jt(o, 1)); else if (k < 4 && o > -2000) h((cj(o) & ~(7u << 13)) | 1 << 13);
    else { u32 a = pc; w(0x17 | 7 << 7); w(I((s32)f - (s32)a, 7, 0, 7, 0x13)); if (k & 1) h(0x9002 | 7 << 7); else w(I(0, 7, 0, 1, 0x67)); } }
  void block() { u32 k = R(40);
    if (k < 16) simple(); else if (k == 16) morph(); else if (k < 21) branch(); else if (k < 23) loop(); else if (k < 25) { if (R(2)) call(); else call2(); } else if (k == 25) indirect(); else if (k == 26) selfmod(); else if (k < 29) divmix(); else if (k == 29) lrsc();
    else if (!F.csr) simple(); else if (k < 33) csr_any(); else if (k == 33) window(); else if (k == 34) w(0x30046073); else if (k == 35) w(0x10500073); else if (k < 38) xret(); else simple(); }
  // whole program: handler at 0x1C000, code from 0, data at 0x30000
  void program(u32 s) {
    if (F.csr) { pc = 0x1C000; w(Cs(0x342, 2, 0, 31)); u32 j0 = pc; w(0); w(I(8, 0, 0, 30, 0x13)); u32 j1 = pc; w(0); w(I(1, 0, 0, 30, 0x13)); u32 j2 = pc; w(0);
      w(Cs(0x341, 2, 0, 31)); w(I(4, 31, 0, 31, 0x13)); w(Cs(0x341, 1, 31, 0)); u32 out = pc; w(0x30200073); u32 rm = pc; w(Cs(0x340, 2, 0, 31)); w(Cs(0x341, 1, 31, 0)); li(30, 0x1800); w(Cs(0x300, 2, 30, 0)); w(0x30200073);
      pc = j0; w(Bt(out - j0, 31, 0, 4)); pc = j1; w(Bt(rm - j1, 31, 30, 0)); pc = j2; w(Bt(rm - j2, 31, 30, 0)); }
    for (u32 a = 0x30000; a < 0x30200; a++) m[a] = g();
    pc = 0; for (int r = 1; r < 32; r++) li(r, r == 2 ? 0x3F000 : r == 8 ? 0x30000 + 4 * R(64) : r == 9 ? 0x30000 + R(200) : R(3) ? g() : R(8) - 4);
    if (F.csr) { li(5, 0x1C000 + (s & 1)); w(Cs(0x305, 1, 5, 0)); if (s & 1) { u32 z = pc; /* vectored mode, if the core has it: entries 3, 7, 11 are inside the handler */ li(5, 0x1C000); w(Cs(0x305, 1, 5, 0)); (void)z; }
      if (F.vec) { u32 z = pc; pc = 0x1D000; for (int i = 0; i < 12; i++) w(Jt(-0x1000 - 4 * i, 0)); pc = z; }
      if (F.vec && (s & 1)) { li(5, 0x1D001); w(Cs(0x305, 1, 5, 0)); }   // vectored: a table of jumps to the handler
      li(5, 0x888); w(Cs(0x304, 1, 5, 0)); li(5, 0); w(Cs(0x340, 1, 5, 0)); }
    u32 top = pc; while (pc < 3000 + R(9000)) block(); if (pc & 2) h(1); w(Jt((s32)top - (s32)pc, 0)); }
};
