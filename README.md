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

- **Pairing rule:** two instructions issue together when neither depends on the other; pairs must be aligned 32-bit instructions
- **Misprediction:** corrected by a 1-cycle flush in the execute stage
- **Atomics** execute on lane A; compressed instructions are expanded in fetch
- **Misaligned loads and stores** complete in hardware as two memory accesses, without a trap
- **Counters:** `mcycle`, `mcycleh`, `minstret`, `minstreth`

---

## Resource Utilization

Synthesized and implemented with **AMD Vivado** for the `xc7a100tcsg324-1`.

| Component / Target | Slice LUTs | Logic LUTs | Memory LUTs | Registers (FF) | DSP48E1 | Block RAM | LUT Utilization |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **SS2W Core (OOC)** | **9,933** | 9,829 | 104 | **3,031** | **12** | **0** | **15.7%** |

---

## Benchmark Metrics

Measured on FPGA **Arty A7-100T**.

| Benchmark | At 25 MHz |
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
| **Vivado** | 2023.2 or later *(optional)* | FPGA builds |

---

## Build & Test

```bash
./build.sh        # smoke test
./run_debug.sh    # RISC-V Debug Module test suite
./run_rvfi.sh     # dual-channel RVFI trace verification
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
├── tb/                         testbenches (smoke, debug, RVFI)
├── tests/                      regression baseline
├── programs/                   smoke test builder
└── docs/                       design notes
```

---

## License

SS2W is licensed under the **MIT License**. See [LICENSE](LICENSE) for details.
