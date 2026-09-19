# Chakra

**Dual-issue in-order superscalar RV32IM core**. Part of the OR5 Labs AstraV core family.

[![CI](https://github.com/OR5-LABS/chakra/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/chakra/actions/workflows/ci.yml)

> **Status: research prototype.** It builds, passes its own self-checking simulations, and passes the official riscv-tests suites for the ISA it claims (see [Test status](#test-status) and [Official RISC-V ISA tests](#official-risc-v-isa-tests)). It has not been through riscv-arch-test (RISCOF), formal verification or silicon, and is not yet production-ready.

## Purpose

The family's throughput core: 2-way in-order superscalar issue for integer workloads.

| | |
|---|---|
| ISA | RV32IM + Zicsr |
| Specialty | Dual issue (SweRV EH1-style) on a small core. |
| License | MIT |

## Microarchitecture

- 3-stage pipeline (F | X | W) that fetches an aligned instruction pair every cycle.
- Lane A executes everything (ALU, branch, jump, load/store, CSR, M, traps); lane B executes simple ALU ops.
- Pairs issue together when there is no intra-bundle RAW/WAW hazard; up to 2 instructions per cycle.

## Build and test

Requirements: Icarus Verilog 12, Python 3, and a RISC-V GCC (needed by `run_isa.sh`; the smoke program is hand-assembled by `programs/build_smoke.py` and needs no toolchain). Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. On Ubuntu, `gcc-riscv64-unknown-elf` works once aliased to the `riscv-none-elf-` prefix (see `.github/workflows/ci.yml`).

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change
./run_isa.sh               # official riscv-tests: rv32ui, rv32um, rv32mi
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline, because most testbenches end with `$finish` and exit 0 even on failure. Every test script also checks its own testbench verdict and exits non-zero on a FAIL, TIMEOUT or missing verdict — except where a deliberate negative control is expected to fail, in which case the script fails if that control stops failing. Some tests include such negative controls, so a baseline can contain expected FAIL lines.

## Test status

Recorded in an Ubuntu 24.04 container (Icarus Verilog 12, GCC 13.2 for RISC-V) on 20 September 2026.

| Script | Exit | PASS lines | FAIL lines | Result |
|---|---|---|---|---|
| `build.sh` | 0 | 1 | 0 | Pass (baseline) |
| `run_debug.sh` | 0 | 2 | 4 | Pass (baseline; 4 FAIL lines are the negative control) |
| `run_isa.sh` | 0 | 56 | 0 | Pass (baseline) |
| `run_rvfi.sh` | 0 | 2 | 0 | Pass (baseline) |

## Official RISC-V ISA tests

`./run_isa.sh` builds the official [riscv-tests](https://github.com/riscv-software-src/riscv-tests) sources vendored in `third_party/compliance/riscv-tests/` against the riscv-tests "p" environment adapted to this core (`third_party/compliance/env_p/`: image linked at `0x8000_0000`, verdict written to a memory-mapped `tohost` at `0x2000_0000`) and runs each one on the unmodified `rtl/chakra_core.sv` inside `tb/chakra_isa_soc.sv` (a unified code+data RAM) driven by `tb/tb_chakra_isa.sv`. The script prints per-test PASS/FAIL/SKIP, a total, and exits non-zero if anything fails. It ends with a negative control — `rv32ui/add` with test 2's expected sum corrupted — which must be reported as failing test 2, proving the harness really executes the test bodies.

Result on 20 September 2026 (same container as above): **56 passed, 0 failed, 10 skipped of 66.**

| Suite | Passed | Failed | Skipped |
|---|---|---|---|
| `rv32ui` (base integer, incl. `fence_i`, `ma_data`) | 42 | 0 | 0 |
| `rv32um` (M extension) | 8 | 0 | 0 |
| `rv32mi` (machine mode) | 6 | 0 | 10 |

Skipped `rv32mi` tests, each because the core does not implement the feature under test (the reasons are printed by the script and listed in its `SKIP` table; no test is silently dropped):

| Test | Reason |
|---|---|
| `ma_addr`, `lh-misaligned`, `lw-misaligned`, `sh-misaligned`, `sw-misaligned` | Chakra completes misaligned loads and stores in hardware (two bus beats), which the ISA permits, so it never raises an address-misaligned exception. `rv32ui/ma_data`, which requires the hardware behavior, passes. |
| `csr` | needs U-mode and the S-mode CSRs; Chakra is machine-mode only (`gandiva_csr` instantiated with `U_MODE=0`). |
| `pmpaddr` | needs PMP; instantiated with `PMP_REGIONS=0`. |
| `breakpoint` | needs the Sdtrig triggers (`tselect`/`tdata1`/`tdata2`); Chakra has the debug halt/abstract-command port but no trigger module. |
| `zicntr` | needs the unprivileged `cycle`/`time`/`instret` counters and `mcounteren`; only the machine-mode counters exist, and there is no `time`. |
| `instret_overflow` | needs a writable `minstret` that can be preloaded near overflow; `minstret` is free-running and read-only to software. |

The suite passes identically with the branch predictor disabled (`BPRED=0` in `rtl/chakra_core.sv`): 56 passed, 0 failed, confirming the predictor is a pure performance optimization.

## Known limitations

- Lane B handles simple ALU ops only.
- `misa` advertises RV32IM only. The RTL additionally decodes compressed (C) instructions and the word atomics (LR.W/SC.W/AMO*.W), but those extensions are not advertised and the `rv32uc`/`rv32ua` suites are not part of this repository's ISA run.
- Machine mode only: no U/S privilege modes, no PMP, no virtual memory, no interrupts wired in the SoC (the core's `irq_*` inputs are tied low), no Sdtrig triggers, no `time` counter.
- `mtvec.MODE` is not implemented: the field is stored as written, but a trap always enters at the `mtvec` base (the fetch ignores PC bit 0), never at `base + 4*cause`. Software that selects vectored mode will not get per-cause vectors.
- Misaligned loads and stores complete in hardware instead of trapping, so the misaligned-exception `rv32mi` tests do not apply (see above).
- No riscv-arch-test (RISCOF) results, riscv-formal proofs, coverage data, FPGA timing closure or ASIC results are published yet.

## Vendored dependencies

- Stateless datapath leaf cells from the AstraV-era Gandiva (ALU, multiply/divide, register file, immediate generator and related packages) are vendored in `shared/gandiva/rtl/`. They are an older snapshot and are **not** kept in sync with [OR5-LABS/gandiva](https://github.com/OR5-LABS/gandiva).
- The co-simulation driver `cosim.py` and golden RV32IM model are vendored in `shared/tools/`.
- The official riscv-tests sources used by `run_isa.sh` are vendored in `third_party/compliance/riscv-tests/` (only the `rv32ui`/`rv32um`/`rv32mi` suites and the `rv64*` sources they include, plus the scalar test macros), under their own BSD license in `third_party/compliance/riscv-tests/LICENSE`. `third_party/compliance/env_p/` is this repository's RV32 adaptation of the riscv-tests "p" environment.

## Design notes

The original author notes are in [`docs/design-notes.md`](docs/design-notes.md). They have not been re-verified; where they disagree with this README, this README and the tests are authoritative.

## The AstraV family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](LICENSE).
