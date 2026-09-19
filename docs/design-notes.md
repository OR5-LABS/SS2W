# Chakra — dual-issue superscalar RV32IM core

The AstraV family's **superscalar throughput class** — the archetype of Western
Digital's SweRV EH1 (2-way in-order superscalar). Chakra fetches an aligned
instruction *pair* every cycle and issues **both** when it is safe to do so,
retiring up to 2 instructions per cycle (CPI < 1) on independent code.

## How dual-issue works

```
   Lane A (primary):   any instruction — ALU / branch / jump / load / store /
                       CSR / MUL-DIV / trap.  Drives memory and control flow.
   Lane B (companion): a simple register-writing ALU op (OP / OP-IMM / LUI /
                       AUIPC), issued alongside A only when independent.
```

Lane B issues together with Lane A **iff** all hold:
- Lane A commits this cycle (not a multi-cycle load or MUL/DIV), and
- Lane A does **not** redirect (no taken branch / jump / trap / MRET), and
- Lane B is a simple ALU op, and
- **no RAW** (`B.rs1/rs2 != A.rd`) and **no WAW** (`B.rd != A.rd`).

Otherwise Lane B re-issues as the next cycle's Lane A. Issue and retire are both
in program order, so the **retire stream is identical to a scalar core's** —
which means Chakra is verified by the *same* golden co-simulation as every other
AstraV core, with zero changes.

## Verification & result

```bash
./build.sh cosim
```
- `[TB] PASS` + `[cosim] MATCH — 142 retires identical` (ISA-correct), and
- `dual-issued pairs = 36` — 142 instructions complete in **359 cycles**
  (vs 431 for the single-issue multi-cycle Kavacha on the same program), a
  direct, measured demonstration of superscalar throughput.

A 4-read / 2-write register file (`chakra_regfile.sv`) feeds the two lanes; the
two ALUs and the MUL/DIV + CSR units are the shared family leaf cells.

## Files
```
rtl/chakra_regfile.sv  32×32 regfile, 4 read + 2 write ports
rtl/chakra_core.sv     dual-issue control + lane A (full) + lane B (ALU)
rtl/chakra_soc.sv      SoC with 2-word instruction fetch
```

## Roadmap to full out-of-order
Chakra v1 is in-order superscalar. The path to a BOOM/CVA6-class **out-of-order**
core (register renaming + reorder buffer + reservation stations) is captured in
[../../docs/ROADMAP.md](../../docs/ROADMAP.md) and the `riscv-superscalar-ooo-cores`
skill.
