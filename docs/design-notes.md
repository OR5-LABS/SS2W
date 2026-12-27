# SS2W — dual-issue superscalar RV32IMAC core

The OR5 family's **superscalar throughput class** — the archetype of Western
Digital's SweRV EH1 (2-way in-order superscalar). SS2W fetches an aligned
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
- Lane A is not a SYSTEM instruction (these go alone), and
- **no RAW** (`B.rs1/rs2 != A.rd`) and **no WAW** (`B.rd != A.rd`).

Otherwise Lane B re-issues as the next cycle's Lane A. Issue and retire are both
in program order, so the **retire stream is identical to a scalar core's**.

## Verification

The retire stream is compared with an instruction-set model; see [../tests.md](../tests.md) for all
tests and results.

A 4-read / 2-write register file (`ss2w_regfile.sv`) feeds the two lanes; the
two ALUs and the MUL/DIV + CSR units are the shared family leaf cells.

## Files
```
rtl/ss2w_regfile.sv  32×32 regfile, 4 read + 2 write ports
rtl/ss2w_core.sv     dual-issue control + lane A (full) + lane B (ALU)
rtl/ss2w_soc.sv      SoC with 2-word instruction fetch
```
