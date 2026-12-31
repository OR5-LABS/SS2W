<div align="center">

# SS2W

**A two-way superscalar RV32IMAC core: two instructions per cycle, in order, in a 5-stage pipeline**

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IMAC-orange?style=flat" alt="ISA"/>
  <img src="https://img.shields.io/badge/Pipeline-5--stage%20dual--issue-purple?style=flat" alt="Pipeline"/>
  <img src="https://img.shields.io/badge/CoreMark%2FMHz-5.29-0969da?style=flat" alt="CoreMark/MHz"/>
  <img src="https://img.shields.io/badge/DMIPS%2FMHz-2.38-0969da?style=flat" alt="DMIPS/MHz"/>
  <img src="https://img.shields.io/badge/Artix--7-120%20MHz-0969da?style=flat" alt="Artix-7 clock"/>
  <a href="https://github.com/OR5-LABS/SS2W/actions/workflows/ci.yml"><img src="https://github.com/OR5-LABS/SS2W/actions/workflows/ci.yml/badge.svg" alt="CI"/></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-green?style=flat" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?style=flat" alt="LinkedIn"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?style=flat" alt="or5.org"/></a>
</p>

</div>

![Block diagram of SS2W: five pipeline stages, two lanes and shared units](diagram.svg)

## Overview

SS2W starts up to two neighbouring instructions in every cycle, in program order. Either of them can be a load, a store, a branch, a jump or a multiply. The fetch unit delivers two instructions of 16 or 32 bits per cycle and is steered by a predictor in block RAM. All memories are clocked, so the core connects directly to block RAM or SRAM macros.

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr_Zifencei` |
| **Pipeline** | 5 stages (`F1`, `F2`, `D`, `X`, `W`), in order |
| **Issue width** | Up to 2 instructions per cycle |
| **Execution units** | Two ALUs; one address, one compare, one jump and one multiply unit, open to both lanes; divider |
| **Branch prediction** | gshare (8,192 × 2 bits), 1,024-entry target buffer, 8-entry return stack |
| **Privilege modes** | Machine |
| **Interrupts** | Machine timer, software and external |
| **Counters** | `cycle`, `instret` and four event counters, 64 bits |
| **Memory interface** | Two instruction words and one data word per cycle, clocked memories, optional wait input |
| **Debug** | Debug port: halt, resume, register access (`RISCV_DEBUG`); two-channel RVFI trace port (`RISCV_FORMAL`) |
| **Target FPGA** | Digilent Arty A7-100T (`xc7a100tcsg324-1`) |

## Features

- **Pairing at any address:** 16-bit and 32-bit instructions pair freely, also across a predicted jump
- **Prediction:** a correct prediction costs no cycle, a correction four
- **Short load and multiply latency:** results are ready after one cycle of delay
- **Misaligned loads and stores** complete in hardware as two memory accesses
- **Precise traps:** illegal and reserved codes, unknown or read-only CSRs, misaligned atomics
- **Exact counters:** `minstret` counts both instructions of a pair
- **Plain SystemVerilog** without vendor primitives

## Performance

Arty A7-100T at 120 MHz, code and data in block RAM, GCC 14.2.0. Benchmark design and commands: [fpga/arty_bench](fpga/arty_bench).

| Benchmark | Per MHz | At 120 MHz |
| :--- | :---: | :---: |
| CoreMark, `rv32im` | **5.285 CoreMark/MHz** | 634.3 CoreMark |
| Dhrystone 2.1, no inlining | **2.381 DMIPS/MHz** | 285.8 DMIPS |
| Embench-IoT, 22 programs, simulation | **1.638** | |

## FPGA Implementation

The core in the benchmark SoC, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1`.

| | |
| :--- | :---: |
| Clock | 120 MHz |
| LUTs | 7,831 |
| Registers | 3,399 |
| DSP blocks | 4 |
| Block RAM (36 Kb / 18 Kb) | 2 / 2 |

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests, Sail reference | 145 / 145 |
| Random programs compared with Spike | 24,000,007 instructions, 0 differences |
| Debug halts at random moments | 370,498 halts, 0 failures |
| All 2<sup>30</sup> 32-bit and all 16-bit instruction codes | 0 decoding errors |
| Regression suite | 4 / 4 scripts |

Full report: [tests.md](tests.md)

## Getting Started

### Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| Verilator | 5.020 or later | Simulation |
| RISC-V GCC | `riscv-none-elf-*` or `riscv64-unknown-elf-*` | Test programs and benchmarks |
| Python | 3.10 or later | Program images |
| Vivado | 2023.2 | FPGA builds |

### Build and test

```bash
./build.sh          # smoke test
./run_tests.sh      # full regression against tests/expected.txt
./run_debug.sh      # debug port
./run_rvfi.sh       # retirement trace of both lanes
./run_directed.sh   # directed tests
./build.sh clean    # remove build artifacts
fpga/arty_bench/bench.sh -f 120   # CoreMark on the board
```

## Parameters

| Parameter | Default | Meaning |
| :--- | :---: | :--- |
| `RESET_PC` | 0 | First instruction |
| `RVC_PAIR` | 1 | 16-bit instructions can be paired |
| `IRQ_EN` | 1 | Timer, software and external interrupt |
| `MEM_STALL` | 0 | Use the wait input `mem_stall` |
| `BTB_BITS`, `BTB_TAG` | 9, 6 | Index and tag bits of the target buffer |

## Repository Layout

```text
SS2W/
├── rtl/                 core, fetch and prediction, ALU, divider, register file, simulation SoC
├── shared/              CSR file, types and 16-bit decoder used by the core
├── sw/                  directed tests
├── programs/            smoke test builder
├── tb/                  testbenches
├── tests/               regression baseline
├── verif/               architecture tests, comparison with Spike
├── fpga/arty_bench/     benchmarks for the Arty A7-100T
└── docs/                design notes
```

## Documentation

- [tests.md](tests.md): test report
- [docs/design-notes.md](docs/design-notes.md): pipeline, pairing rules, prediction, latencies
- [verif/README.md](verif/README.md): architecture tests and random comparison
- [fpga/arty_bench/README.md](fpga/arty_bench/README.md): benchmarks on the board

## License

[MIT License](LICENSE)
