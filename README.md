<div align="center">

# SS2W

**High-Throughput 2-Way In-Order Superscalar RV32IM RISC-V Core**

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?logo=linkedin&logoColor=white" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-purple?logo=google-chrome&logoColor=white" alt="Visit or5.org"/></a>
</p>

</div>

A compact **RV32IMAC** dual-issue in-order superscalar core written in SystemVerilog. It achieves high instruction throughput via a dual-issue pipeline (Lane A full-execution + Lane B ALU) while maintaining a compact footprint and zero third-party RTL dependencies.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC + Zicsr` |
| **Pipeline** | 3-stage dual-issue superscalar (Fetch / Execute / Writeback) |
| **Issue Width** | 2-way in-order (Lane A: full ALU/MDU/LSU/CSR; Lane B: simple ALU) |
| **Branch Predictor** | gshare BHT (256 × 2-bit) + 64-entry BTB + 8-entry return address stack |
| **Memory Map** | 32 KB IMEM (`0x0000_0000`), 32 KB DRAM (`0x8000_0000`), Tohost (`0x2000_0000`) |
| **Debug** | RISC-V Abstract Command Debug Port (`-DRISCV_DEBUG`) |
| **Formal** | Dual-channel RISC-V Formal Interface (`-DRISCV_FORMAL`) |
| **Target FPGA** | Digilent Arty A7-100T (`xc7a100tcsg324-1`) |

---

## Features

- **Dual-Issue Superscalar Pipeline**: Fetches aligned instruction pairs and issues concurrently whenever no intra-bundle RAW/WAW dependency exists.
- **Dedicated Execution Lanes**:
  - **Lane A**: Full ALU operations, multi-cycle multiply/divide, loads/stores, branch/jump handling, and CSR manipulation.
  - **Lane B**: Symmetric integer ALU for parallel arithmetic and logical operations.
- **Branch Prediction**: gshare BHT, direct-mapped BTB, and a return address stack for `JALR` returns; mispredictions are corrected by a 1-cycle flush in the X stage.
- **Atomics & Compressed Code**: `LR.W`/`SC.W` and the AMO operations on lane A, plus RVC decompression in fetch (paired issue applies to 32-bit aligned instructions).
- **Hardware Misalignment Support**: Automatically resolves misaligned load and store memory accesses across consecutive bus cycles without raising exceptions.
- **Hardware CSR & Performance Counters**: `mcycle`, `mcycleh`, `minstret`, and `minstreth` counters.
- **Integrated RVFI & Debug**: Built-in dual-channel formal interface verification and abstract register/memory debug interface.

---

## Resource Utilization

Synthesized and implemented with **AMD Vivado** targeting the **Digilent Arty A7-100T** FPGA (`xc7a100tcsg324-1`).

| Component / Target | Slice LUTs | Logic LUTs | Memory LUTs | Registers (FF) | DSP48E1 | Block RAM | LUT Utilization |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **SS2W Core (OOC)** | **9,933** | 9,829 | 104 | **3,031** | **12** | **0** | **15.7%** |

- **Target Device**: Digilent Arty A7-100T (`xc7a100tcsg324-1`)
- **Slice LUTs**: 9,933 (9,829 Logic, 104 Memory / LUTRAM) — 15.7% utilization (out of 63,400)
- **Flip-Flops (Registers)**: 3,031
- **DSP Slices (DSP48E1)**: 12
- **Block RAM**: 0 BRAM

---

## Benchmark Metrics

Measured on FPGA **Arty A7-100T**.

| Benchmark | FPGA (Arty A7-100T @ 25 MHz) |
| :--- | :--- |
| **CoreMark 1.0** (10 iterations) | **3.78 CoreMark/MHz** |
| **Dhrystone 2.1** (1,000 runs) | **1.478 DMIPS/MHz** |

Detailed results: **[tests.md](tests.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.0 or later | Cycle-accurate C++ simulation model |
| **Python** | 3.10 or later | Smoke-test hex generation |
| **Vivado** | 2023.2 or later *(optional)* | FPGA synthesis & implementation on Arty A7-100T |

---

## Build & Test

### Makefile targets

```bash
make              # compile RTL + run Verilator smoke test
make test         # full regression suite (run_tests.sh)
make debug        # RISC-V Debug Module test suite
make rvfi         # dual-channel RVFI trace verification
make clean        # remove simulation and build artifacts
make help         # list all targets
```

### `build.sh` actions

```bash
./build.sh        # smoke test (default)
./build.sh sim    # same as above
./build.sh clean  # remove build artifacts
```

Per-test details and results: **[tests.md](tests.md)**.

---

## Repository Layout

```text
SS2W/
├── Makefile                    top-level build & test entry point
├── build.sh                    simulation driver
├── run_tests.sh                regression runner (checks tests/expected.txt)
├── run_debug.sh                debug module test
├── run_rvfi.sh                 RVFI trace test
├── tests.md                    verification & test report
├── rtl/
│   ├── ss2w_core.sv            2-way superscalar core
│   ├── ss2w_regfile.sv         multi-port register file
│   └── ss2w_soc.sv             SoC wrapper with IMEM/DRAM/tohost
├── shared/three_sipp_esr/rtl/  shared sub-modules
├── tb/                         testbenches (smoke, debug, RVFI)
├── tests/                      regression baseline
├── programs/                   smoke test builder
└── docs/                       design notes
```

---

## License

SS2W is licensed under the **MIT License**. See [LICENSE](LICENSE) for details.
