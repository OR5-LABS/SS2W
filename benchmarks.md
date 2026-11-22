# Benchmark Reports — Chakra

Detailed results from running CoreMark 1.0 and Dhrystone 2.1 on the **Chakra** 2-way in-order superscalar RV32IM processor core. Measurements are taken in cycle-accurate Verilator simulation at a 50 MHz equivalent clock.

---

## Benchmark Summary

| Benchmark | Score | Metric | Dual-Issue Pairs |
| :--- | :---: | :---: | :---: |
| **CoreMark 1.0** | **3.78** | CoreMark / MHz | 780,331 pairs |
| **Dhrystone 2.1** | **1.48** | DMIPS / MHz | 114,707 pairs |

---

## Reproducing the Results

Build the Verilator simulator and run the benchmarks:

```bash
make          # or ./build.sh
make bench    # runs both coremark and dhrystone
```

Or invoke each suite individually:

```bash
make coremark    # or: cd coremark && ./run_coremark.sh
make dhrystone   # or: cd dhrystone && ./run_dhrystone.sh
```

---

## CoreMark 1.0

CoreMark exercises list processing, matrix manipulation, state-machine transitions, and CRC validation. The 2-way superscalar pipeline issues aligned instruction pairs simultaneously when no RAW/WAW hazards exist.

| Metric | Measurement (50 MHz eq.) |
| :--- | :---: |
| Iterations | 10 |
| Total Execution Cycles | 2,641,004 |
| Cycles per Iteration | 264,100 |
| Instructions Retired | 3,174,896 |
| Dual-Issued Pairs | 780,331 |
| **CoreMark / MHz** | **3.78** |

### Compiler Configuration
- **Toolchain**: `riscv64-unknown-elf-gcc` 13.2.0
- **Flags**: `-O2 -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles -fno-pic -Wl,--no-relax -fno-builtin`
- **Memory Layout**: Text/rodata in 32 KB IMEM (`0x0000_0000`), Data/BSS/Stack in 32 KB DRAM (`0x8000_0000`)

---

## Dhrystone 2.1

Dhrystone 2.1 is an integer benchmark measuring synthetic execution throughput. The DMIPS score is normalized against the VAX 11/780 baseline (1,757 Dhrystones/sec = 1.0 DMIPS).

| Metric | Measurement (50 MHz eq.) |
| :--- | :---: |
| Number of Runs | 1,000 |
| Total Execution Cycles | 399,638 |
| Instructions Retired | 490,029 |
| Dual-Issued Pairs | 114,707 |
| Dhrystones / Second | 129,855 |
| DMIPS | 73.91 |
| **DMIPS / MHz** | **1.48** |

### Compiler Configuration
- **Toolchain**: `riscv64-unknown-elf-gcc` 13.2.0
- **Flags**: `-O2 -march=rv32im -mabi=ilp32 -nostdlib -nostartfiles -fno-pic -Wl,--no-relax -fno-builtin`
