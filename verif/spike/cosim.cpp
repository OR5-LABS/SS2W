// SS2W against Spike, instruction by instruction. cosim <first seed> <seeds> <instructions per seed> [verbose]
// The core retires up to two instructions per cycle; they are compared one after the other in program
// order (A, then B). Every instruction: PC, encoding (32-bit ones), trap or not, destination register and
// value, the words it stored, and the RVFI report of its source registers and next PC. After the
// instructions of a cycle: mstatus, mie, mtvec, mscratch, mepc, mcause, mtval and minstret (the core
// changes them one cycle after the instruction has left the execute stage; they are read then).
// The memories are compared at the end of each program.
// Interrupts: the core chooses the moment. Spike then gets the same lines and must take the same
// interrupt at the same PC. An enabled interrupt whose line stays high must be taken at once: after the
// pair that is already in the execute stage, and directly after a CSR write or MRET that enables it.
// Every difference that is accepted is counted under its name and printed at the end.
#include "Vdut.h"
#include "Vdut___024root.h"
#include "verilated.h"
#include "ref.h"
#include "gen.h"
#include "core.h"            // ISA string, features, accepted differences of this core
#include <cstdio>
#include <deque>
#include <map>
#include <string>
typedef uint64_t u64;
static std::map<std::string, u64> ok, seen;
struct Chk { const char *n; int csr; u32 d, r; };
int main(int ac, char **av) {
  int s0 = ac > 1 ? atoi(av[1]) : 1, cnt = ac > 2 ? atoi(av[2]) : 20, N = ac > 3 ? atoi(av[3]) : 10000; bool vb = ac > 4;
  const char *e = getenv("RVFI"); bool rvfi = !e || atoi(e);
  u64 tot = 0, traps = 0, irqs = 0, cyc = 0, pairs = 0; Feat F; core_features(F);
  for (int s = s0; s < s0 + cnt; s++) {
    static Ref *ref = nullptr; delete ref; ref = new Ref(core_isa(), CORE_PRIV, CORE_PMP); Ref &r = *ref; memset(r.mem, 0, MEMB); for (int i = 0; i < 32; i++) r.s()->XPR.write(i, 0);
    Gen g(s, r.mem, F); g.program(s);
    VerilatedContext cx; Vdut t{&cx}; auto &memc = t.rootp->dut__DOT__memc; for (u32 a = 0; a < MEMB; a += 4) memc[a / 4] = r.word(a);
    std::mt19937 q(s * 7 + 1); std::deque<Store> ds; int n = 0, idle = 0, run = 0, held[3] = {0, 0, 0}, pendn = 0; bool usei = CORE_IRQ && s % 4;
    bool evalnow = false, plainstore = false, afterirq = false; u32 high = 0; std::deque<std::string> hist; char b[400];
    t.rst = 1; t.irq = 0; t.clk = 0; t.eval();
    auto lines = [](u32 v) { return (v & 1) << 7 | (v >> 1 & 1) << 3 | (v >> 2 & 1) << 11; };
    auto fail = [&](const std::string &w) { printf("DIFFERENCE seed %d instruction %d: %s\n", s, n, w.c_str()); for (auto &h : hist) printf("   %s\n", h.c_str());
      printf("   core  A v=%d pc=%08x in=%08x trap=%d we=%d x%d=%08x | B v=%d pc=%08x in=%08x we=%d x%d=%08x\n", t.av, t.apc, t.ain, t.atrap, t.awe, t.ard, t.aval, t.bv, t.bpc, t.bin, t.bwe, t.brd, t.bval);
      printf("   core  mstatus=%08x mcause=%08x mepc=%08x mtval=%08x mie=%08x mtvec=%08x mscratch=%08x minstret=%llx\n", t.c_mstatus, t.c_mcause, t.c_mepc, t.c_mtval, t.c_mie, t.c_mtvec, t.c_mscratch, (unsigned long long)t.c_minstret);
      printf("   spike pc=%08x mstatus=%08x mcause=%08x mepc=%08x mtval=%08x mie=%08x mtvec=%08x mscratch=%08x minstret=%llx\n", r.pc(), r.csr(0x300), r.csr(0x342), r.csr(0x341), r.csr(0x343), r.csr(0x304), r.csr(0x305), r.csr(0x340), (unsigned long long)r.s()->minstret->read()); return 1; };
    struct { bool v; u32 lastcsr, raw; bool trapped; u32 x[7]; u64 instret; } pd = {false};
    bool stop = false;
    for (u64 c = 0; n < N && !stop; c++) {
      t.clk = 1; t.eval(); t.clk = 0; if (c == 4) t.rst = 0;
      if (usei && c > 300) for (int i = 0; i < 3; i++) { if (held[i] > 0) held[i]--; else if (q() % (s % 4 == 2 ? 60 : 300) == 0) held[i] = 1 + q() % (s % 4 == 3 ? 200 : 40); t.irq = (t.irq & ~(1 << i)) | (held[i] > 0) << i; }
      t.eval(); if (c < 5) continue; cyc++;
      if (t.perr) return fail("memory protocol: access while the memory is busy, or an address on the wrong port");
      high &= t.irq;
      if (t.irdr) seen["fetch starts an instruction again without prediction (irdr), cycles"]++;
      if (pd.v) { pd.v = false; static const char *nm[] = {"mstatus", "mie", "mtvec", "mscratch", "mepc", "mcause", "mtval"}; static const int num[] = {0x300, 0x304, 0x305, 0x340, 0x341, 0x342, 0x343};
        u32 d[] = {t.c_mstatus, t.c_mie, t.c_mtvec, t.c_mscratch, t.c_mepc, t.c_mcause, t.c_mtval};
        for (int i = 0; i < 7; i++) if (d[i] != pd.x[i]) { const char *why = accept(num[i], d[i], pd.x[i], pd.lastcsr, pd.raw, pd.trapped, r); if (!why) { sprintf(b, "%s after the last instruction: core %08x, Spike %08x", nm[i], d[i], pd.x[i]); return fail(b); } ok[why]++; r.s()->csrmap[num[i]]->write(d[i]); if (r.csr(num[i]) != d[i]) return fail(std::string("accepted value cannot be set in Spike: ") + nm[i]); }
        if (t.c_minstret != pd.instret) { sprintf(b, "minstret after the last instruction: core %llx, Spike %llx", (unsigned long long)t.c_minstret, (unsigned long long)pd.instret); return fail(b); } }
      if (t.av || t.bv) {
        idle = 0; if (!t.av) return fail("B retires without A"); pairs += t.bv;
        // an enabled interrupt whose line was high since the previous retirement
        if (CORE_IRQ && n) { u32 en = lines(high) & r.csr(0x304); bool gl = r.csr(0x300) & 8;
          if (en && gl) { if (evalnow) return fail("interrupt pending and enabled by the CSR write or MRET just executed, but the next instruction runs first");
            if (++pendn > 1) return fail("an enabled interrupt is not taken"); seen["pair that was in the execute stage when the interrupt line rose"]++; } else pendn = 0; }
        u32 lastcsr = 0, raw = 0; bool ret = true;
        for (int k = 0; k < 2 && (k ? t.bv : t.av); k++) {
          u32 dpc = k ? t.bpc : t.apc, din = k ? t.bin : t.ain, drd = k ? t.brd : t.ard, dval = k ? t.bval : t.aval; bool dtrap = k ? false : t.atrap, dwe = (k ? t.bwe : t.awe) && drd;
          u32 pc = r.pc(); raw = r.word(pc); if (hist.size() > 9) hist.pop_front(); sprintf(b, "%08x: %08x %c", pc, raw, 'A' + k); hist.push_back(b); if (vb) puts(b);
          if (dpc != pc) return fail("PC");
          if ((raw & 3) == 3 && !dtrap && din != raw) return fail("encoding");
          if ((k ? false : t.aintr) != afterirq) return fail(afterirq ? "RVFI: rvfi_intr is not set for the first instruction of the handler" : "RVFI: rvfi_intr is set without an interrupt"); afterirq = false;
          if (rvfi) for (int j = 0; j < 2; j++) { u32 a = j ? (k ? t.brs2 : t.ars2) : (k ? t.brs1 : t.ars1), v = j ? (k ? t.brs2v : t.ars2v) : (k ? t.brs1v : t.ars1v);
            if (!dtrap && v != (u32)r.s()->XPR[a]) { sprintf(b, "RVFI: rs%d x%u: core %08x, Spike %08x", j + 1, a, v, (u32)r.s()->XPR[a]); return fail(b); } }
          bool sc = (raw & 0xF800707F) == 0x1800202F, lr = (raw & 0xF800707F) == 0x1000202F;
          if (sc && !dtrap && plainstore) { u32 a = r.s()->XPR[raw >> 15 & 31]; bool wrote = !ds.empty();
            if ((drd ? dval == 1 : !wrote) && r.p->get_mmu()->check_load_reservation(a, 4)) { ok["SC fails after another store of this hart since LR (Zalrsc: SC may fail spuriously; not a constrained loop)"]++; r.p->get_mmu()->yield_load_reservation(); } }
          u32 cn = 0; lastcsr = 0; bool xret = raw == 0x30200073; if ((raw & 0x7f) == 0x73 && (raw >> 12 & 3)) cn = raw >> 20;
          ret = r.step();
          if (!ret && !dtrap) return fail("Spike traps, the core does not"); if (ret && dtrap) return fail("the core traps, Spike does not");
          if (ret && cn && ((raw >> 12 & 3) == 1 || (raw >> 15 & 31))) lastcsr = cn;
          evalnow = ret && (xret || (lastcsr >= 0x300 && lastcsr <= 0x306) || lastcsr == 0x344);
          n++; tot++; if (!ret) { traps++; seen["cause " + std::to_string(r.csr(0x342))]++; if (++run > 300) stop = true; } else run = 0;
          unsigned rd = 0; u32 v = 0; bool we = ret && r.reg(rd, v); if (we && rd == 0) we = false;
          if (we && cn && dwe && drd == rd && dval != v) { const char *why = accept_read(cn, dval, v, t.rmip); if (why) { ok[why]++; v = dval; r.s()->XPR.write(rd, (s32)v); } }
          if (dwe != we || (we && (drd != rd || dval != v))) { sprintf(b, "register: core we=%d x%d=%08x, Spike we=%d x%u=%08x", dwe, drd, dval, we, rd, v); return fail(b); }
          if (rvfi && (k ? t.bpcw : t.apcw) != r.pc()) { sprintf(b, "RVFI: next pc: core %08x, Spike %08x", k ? t.bpcw : t.apcw, r.pc()); return fail(b); }
          std::vector<Store> st; if (ret) r.stores(st);
          if (rvfi && ((k ? t.bwmask : t.awmask) != 0) != !st.empty()) return fail("RVFI: rvfi_mem_wmask does not say whether the instruction stored");
          for (auto &x : st) { if (ds.empty()) return fail("store missing"); Store y = ds.front(); ds.pop_front(); if (y.a != (x.a & (MEMB - 1)) || y.d != x.d || y.m != x.m) { sprintf(b, "store: core [%x]=%08x/%08x, Spike [%x]=%08x/%08x", y.a, y.d, y.m, x.a, x.d, x.m); return fail(b); } }
          if (lr && ret) plainstore = false; else if (!st.empty() && (raw & 0x7f) != 0x2f) plainstore = true;
          if (sc && ret) seen[we && v ? "SC failed" : "SC stored"]++;
          if (k) seen[std::string("B is a ") + ((raw & 3) != 3 ? "16-bit instruction" : (raw & 0x7f) == 3 ? "load" : (raw & 0x7f) == 0x23 ? "store" : (raw & 0x7f) == 0x63 ? "branch" : (raw & 0x6f) == 0x67 || (raw & 0x7f) == 0x6f ? "jump" : (raw & 0xfe00007f) == 0x02000033 ? "multiply" : "other")]++;
        }
        if (!ds.empty()) return fail("the core stored something that Spike does not store");
        // trap state after the instructions of this cycle: the core shows it in the next cycle
        pd = {true, lastcsr, raw, !ret, {r.csr(0x300), r.csr(0x304), r.csr(0x305), r.csr(0x340), r.csr(0x341), r.csr(0x342), r.csr(0x343)}, r.s()->minstret->read()};
        high = t.irq;
      } else if (++idle > 2000) return fail("the core stopped");
      if (t.wv) { u32 m = 0; for (int i = 0; i < 4; i++) if (t.wb >> i & 1) m |= 255u << (8 * i); ds.push_back({t.wa & (MEMB - 1) & ~3u, t.wd & m, m}); }
      // the interrupt that the core takes now, after everything that has retired
      if (t.irq_now) { if (pd.v) return fail("an interrupt is taken before the CSR changes of the last instruction are visible"); if (!ds.empty()) return fail("a store is on the way while an interrupt is taken");
        r.s()->mip->backdoor_write_with_mask(0x888, lines(t.pmip)); u32 was = r.pc(); bool ret = r.step(); r.s()->mip->backdoor_write_with_mask(0x888, 0);
        if (ret || !(r.csr(0x342) >> 31) || r.csr(0x341) != was) return fail("the core took an interrupt that Spike does not take");
        if (t.irq_pc != was) { sprintf(b, "interrupt: return address of the core %08x, Spike %08x", t.irq_pc, was); return fail(b); }
        if (t.irq_cause != (r.csr(0x342) & 31)) { sprintf(b, "interrupt: cause of the core %d, Spike %d", t.irq_cause, r.csr(0x342) & 31); return fail(b); }
        if (evalnow) seen["interrupt directly after the CSR write or MRET that enables or could enable it"]++; irqs++; seen["interrupt " + std::to_string(r.csr(0x342) & 31)]++;
        sprintf(b, "interrupt %d at %08x", r.csr(0x342) & 31, was); if (hist.size() > 9) hist.pop_front(); hist.push_back(b); if (vb) puts(b);
        pendn = 0; evalnow = false; afterirq = true; idle = 0; }
    }
    // memory at the end; the instruction in the execute stage may have stored already
    for (u32 a = 0; a < MEMB; a += 4) if (memc[a / 4] != r.word(a)) { bool p = false; for (auto &x : ds) p |= x.a == a; if (t.wv && (t.wa & (MEMB - 1) & ~3u) == a) p = true; if (!p) { printf("DIFFERENCE seed %d: memory %05x core %08x Spike %08x\n", s, a, (u32)memc[a / 4], r.word(a)); return 1; } }
  }
  printf("OK seeds %d..%d: %lu instructions equal to Spike, %lu as second of a pair, %lu traps, %lu interrupts, %lu cycles\n", s0, s0 + cnt - 1, tot, pairs, traps, irqs, cyc);
  for (auto &x : seen) printf("  %s: %lu\n", x.first.c_str(), x.second); for (auto &x : ok) printf("  accepted: %s: %lu\n", x.first.c_str(), x.second);
  return 0;
}
