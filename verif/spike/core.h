// SS2W: what the core has and which differences the specification allows.
#define CORE_PRIV "m"
#define CORE_PMP 0
#ifndef CORE_IRQ
#define CORE_IRQ 1
#endif
// ZCB=0: the core and the reference have no Zcb; its 16-bit codes are generated and must trap.
// ZCB=1: the reference has Zcb (for experiments).  ZCB=2: the codes are not generated.
#ifndef ZCB
#define ZCB 0
#endif
static const char *core_isa() { return ZCB == 1 ? "rv32imac_zicsr_zifencei_zicntr_zicclsm_zcb" : "rv32imac_zicsr_zifencei_zicntr_zicclsm"; }
// ILLSKIP: bit n switches off case n of Gen::illegal() (to go on while a difference is open). 0 = everything.
#ifndef ILLSKIP
#define ILLSKIP 0
#endif
static void core_features(Feat &F) {
  F.skip = ILLSKIP;
  F.zb = F.zicond = false; F.zcb = ZCB != 2;   // Zb* and Zicond do not exist: their encodings are generated and must trap
  F.rcsr = {0x300, 0x301, 0x304, 0x305, 0x310, 0x340, 0x341, 0x342, 0x343, 0x344, 0xB00, 0xB02, 0xB80, 0xB82, 0xC00, 0xC02, 0xC80, 0xC82, 0xF11, 0xF12, 0xF13, 0xF14, 0xF15,
            0x320, 0xB03, 0xB86, 0x323, 0xB07, 0xB1F, 0x33F, 0x7B0, 0x7B1, 0x015, 0x5C0, 0x180, 0x100, 0x105, 0x141, 0x001, 0xC20, 0xFFF, 0x3A0, 0x3B0};
  F.wcsr = {0x340, 0x341, 0x342, 0x343, 0x340, 0x341, 0xB02, 0xB82, 0xB00, 0x344, 0x310, 0xF14, 0xC02, 0x7B0, 0xB03, 0x323};
}
static bool hpm(u32 c) { return (c >= 0xB03 && c <= 0xB06) || (c >= 0xB83 && c <= 0xB86) || (c >= 0x323 && c <= 0x326); }
// state that differs after an instruction: the reason if the specification allows it, else null.
// `raw` is the instruction, `written` the CSR it wrote (0: none), `trapped` whether it trapped.
static const char *accept(int csr, u32 d, u32 s, u32 written, u32 raw, bool trapped, Ref &r) {
  if (csr == 0x305 && written == 0x305 && (s & 3) == 1 && d == (s & ~3u)) return "mtvec.MODE is WARL: this core has direct mode only";
  if (csr == 0x342 && trapped && (raw & 0x7f) == 0x2f && ((d == 6 && s == 7) || (d == 4 && s == 5)) && (r.csr(0x343) & 3)) return "misaligned LR/SC/AMO: misaligned exception instead of access fault (A extension allows both)";
  return nullptr; }
// a CSR read whose value depends on the implementation
static const char *accept_read(u32 csr, u32 d, u32 s, u32 mip) { (void)s;
  if (csr == 0xB00 || csr == 0xC00 || csr == 0xB80 || csr == 0xC80) return "mcycle counts clock cycles";
  if (csr == 0x344 && d == ((mip & 1) << 7 | (mip >> 1 & 1) << 3 | (mip >> 2 & 1) << 11)) return "mip shows the interrupt lines";
  if (csr == 0xF12 && d == 0x41535452) return "marchid is chosen by the implementation";
  if (hpm(csr)) return "mhpmcounter3..6 and mhpmevent3..6 are implemented; Spike reads them as zero";
  return nullptr; }
