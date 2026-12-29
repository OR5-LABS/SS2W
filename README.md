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
| **Pipeline** | 5 stages, in order: two for fetch, decode, execute, writeback |
| **Issue Width** | 2 instructions per cycle; either can be a load, store, branch, jump or multiply, one of each kind per pair |
| **Branch Predictor** | gshare (8,192 × 2-bit) + 1,024-entry BTB, both in block RAM, + 8-entry return address stack |
| **Memory Interface** | Two instruction words and one data word per cycle, for clocked memories (data one cycle after the address), with an optional wait input |
| **Interrupts** | Machine timer, software and external |
| **Memory Map** | 32 KB IMEM (`0x0000_0000`), 32 KB DRAM (`0x8000_0000`), Tohost (`0x2000_0000`) |
| **Debug** | RISC-V Abstract Command Debug Port (`-DRISCV_DEBUG`) |
| **Formal** | Dual-channel RISC-V Formal Interface (`-DRISCV_FORMAL`) |
| **Target FPGA** | Digilent Arty A7-100T (`xc7a100tcsg324-1`) |

---

## Features

- **Pairing rule:** two neighbouring instructions start together when the second does not need the first; 16-bit and 32-bit instructions pair at any address
- **Prediction:** a correct one costs nothing, a wrong one four cycles
- **Loads and multiplies** deliver their result with one cycle of delay
- **Atomics, divides, CSR and system instructions** go alone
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

Code and data are read with the normal one-cycle delay of block RAM.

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
│   ├── ss2w_pkg.sv             shared types
│   ├── ss2w_fetch.sv           fetch, prediction, instruction queue
│   ├── ss2w_core.sv            decode, execute, writeback, traps, debug
│   ├── ss2w_alu.sv             ALU
│   ├── ss2w_div.sv             divider
│   ├── ss2w_regfile.sv         register file, 4 read and 2 write ports
│   └── ss2w_soc.sv             SoC wrapper with IMEM/DRAM/tohost
├── shared/three_sipp_esr/rtl/  shared sub-modules
├── tb/                         testbenches (smoke, debug, halt, RVFI)
├── sw/directed/                directed test programs
├── tests/                      regression baseline
├── verif/                      architecture tests, comparison with Spike, results
├── fpga/arty_bench/            benchmarks on the Arty A7-100T
├── programs/                   smoke test builder
└── docs/                       design notes
```

---

## License

SS2W is licensed under the **MIT License**. See [LICENSE](LICENSE) for details.
