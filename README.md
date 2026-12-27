<div align="center">

# SS2W

**High-Throughput 2-Way In-Order Superscalar RV32IM RISC-V Core**

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?logo=linkedin&logoColor=white" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-purple?logo=google-chrome&logoColor=white" alt="Visit or5.org"/></a>
</p>

</div>

A compact dual-issue **RV32IMAC** core written in SystemVerilog, with no third-party RTL dependencies.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC + Zicsr + Zifencei + Zicntr`, machine mode |
| **Pipeline** | 3-stage dual-issue superscalar (Fetch / Execute / Writeback) |
| **Issue Width** | 2-way in-order (Lane A: full ALU/MDU/LSU/CSR; Lane B: simple ALU) |
| **Branch Predictor** | gshare BHT (256 × 2-bit) + 64-entry BTB + 8-entry return address stack |
| **Memory Interface** | Two instruction words and one data word, read in the same cycle as the address |
| **Memory Map** | 32 KB IMEM (`0x0000_0000`), 32 KB DRAM (`0x8000_0000`), Tohost (`0x2000_0000`) |
| **Debug** | RISC-V Abstract Command Debug Port (`-DRISCV_DEBUG`) |
| **Formal** | Dual-channel RISC-V Formal Interface (`-DRISCV_FORMAL`) |
| **Target FPGA** | Digilent Arty A7-100T (`xc7a100tcsg324-1`) |

---

## Features

- **Pairing rule:** two instructions issue together when neither depends on the other; pairs must be aligned 32-bit instructions
- **Misprediction:** corrected by a 1-cycle flush in the execute stage
- **Atomics** execute on lane A; compressed instructions are expanded in fetch
- **Misaligned loads and stores** complete in hardware as two memory accesses, without a trap
- **Counters:** `mcycle` and `minstret`, 64 bits wide; `minstret` counts both instructions of a pair
- **Traps:** illegal and reserved encodings, accesses to missing or read-only CSRs, misaligned atomics

---

## Performance

Measured on a Digilent Arty A7-100T at 25 MHz, code and data in on-chip block RAM, GCC 14.2.0. CoreMark uses the unmodified EEMBC sources and runs for more than 10 seconds; Dhrystone is built without inlining.

| Benchmark | Score | at 25 MHz |
| :--- | :---: | :---: |
| CoreMark, `rv32im` | **4.675 CoreMark/MHz** | 116.9 CoreMark |
| Dhrystone 2.1 | **1.859 DMIPS/MHz** | 46.5 DMIPS |

The core reads memory in the same cycle as the address; the board design provides this with block RAMs that read on the falling clock edge. The scores apply to such a memory.

Board logs and the steps to reproduce the scores: [fpga/arty_bench/](fpga/arty_bench/). Details: [tests.md](tests.md).

---

## FPGA Implementation

Core only, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1` (slowest speed grade).

| | |
| :--- | :---: |
| Clock (timing met) | 25 MHz |
| LUTs | 10,088 |
| Registers | 2,813 |
| DSP blocks | 12 |
| Block RAM | 0 |

---

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (`riscv-arch-test`, Sail reference) | **145 / 145** |
| Random-instruction lockstep against a reference model | 2.6 million instructions, 0 mismatches |
| Upstream `riscv-tests` | 76 / 78; the other two test triggers and memory protection |
| Regression suite | 4 / 4 scripts |

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.0 or later | Cycle-accurate C++ simulation model |
| **Python** | 3.10 or later | Smoke-test hex generation |
| **RISC-V GCC** | `riscv-none-elf-*` or `riscv64-unknown-elf-*` | Directed tests and benchmarks |
| **Vivado** | 2023.2 or later *(optional)* | FPGA builds |

---

## Build & Test

```bash
./build.sh        # smoke test
./run_debug.sh    # RISC-V Debug Module test suite
./run_rvfi.sh     # dual-channel RVFI trace verification
./run_directed.sh # directed tests, one program per defect found
./run_tests.sh    # regression checked against tests/expected.txt
./build.sh clean  # remove build artifacts
```

`make` runs the smoke test; `make help` lists the shortcuts for the other scripts.

---

## Repository Layout

```text
SS2W/
├── rtl/
│   ├── ss2w_core.sv            2-way superscalar core
│   ├── ss2w_regfile.sv         multi-port register file
│   └── ss2w_soc.sv             SoC wrapper with IMEM/DRAM/tohost
├── shared/three_sipp_esr/rtl/  shared sub-modules
├── tb/                         testbenches (smoke, debug, halt, RVFI)
├── sw/directed/                directed test programs
├── tests/                      regression baseline
├── verif/                      architecture test setup and results
├── fpga/arty_bench/            benchmarks on the Arty A7-100T
├── programs/                   smoke test builder
└── docs/                       design notes
```

---

## License

SS2W is licensed under the **MIT License**. See [LICENSE](LICENSE) for details.
