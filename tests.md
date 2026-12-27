# Verification and test report: SS2W

SS2W is a dual-issue, in-order RV32IMAC core with Zicsr, Zifencei and Zicntr, machine mode only.
All results below belong to RTL commit `983c88f`. Simulator: Verilator 5.036.

## 1. Summary

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (`riscv-arch-test` `ff048d2`, Sail 0.17.1 reference) | **145 / 145** |
| Random lockstep against an instruction-set model | 2.6 million instructions, 0 mismatches |
| Upstream `riscv-tests` (`d11abcf`) | 76 / 78, the other two test features this core does not have |
| Repository regression (`run_tests.sh`) | 4 / 4 scripts |
| CoreMark and Dhrystone on the Arty A7-100T | validated, 4.675 CoreMark/MHz and 1.859 DMIPS/MHz at 25 MHz |

## 2. Repository regression

`run_tests.sh` compares the exit code and the number of PASS and FAIL lines of every script with
`tests/expected.txt`.

| Script | What it checks | PASS lines | Expected FAIL lines |
| :--- | :--- | :---: | :---: |
| `build.sh` | Smoke program: ALU, multiply and divide, branches, loads and stores, CSR access, one trap | 1 | 0 |
| `run_debug.sh` | Halt, register read and write, resume, `EBREAK` into debug mode, and a negative control that must fail | 2 | 4 |
| `run_rvfi.sh` | Consistency of the retirement trace of both lanes | 2 | 0 |
| `run_directed.sh` | One program for each defect found by the methods below | 14 | 0 |

The directed programs in `sw/directed/`:

| Program | Checks |
| :--- | :--- |
| `md_after_misaligned` | A multiply or divide right after a misaligned load uses the complete value |
| `reserved_op` | Reserved encodings trap, alone and as the second instruction of a pair |
| `csr_unknown`, `csr_illegal` | Accesses to CSRs that do not exist and writes to read-only CSRs trap |
| `csr_warl`, `mepc_bit0`, `misa_mtvec` | `mstatus`, `mie`, `mepc` and `mtvec` keep implemented bits only; `misa` reports RV32IMAC |
| `mcycle_write`, `minstret_write` | The machine counters are writable |
| `minstret_pairs` | `minstret` counts both instructions of a pair and none that traps |
| `amo_misaligned` | Misaligned atomics trap and leave memory unchanged |
| `wfi`, `hint` | `WFI` and the compressed HINT encodings are legal |
| `halt_stress` | Debug halts at random moments neither drop nor repeat an instruction |

## 3. RISC-V architecture tests

Every test compares its results with values computed by the Sail RISC-V model.

| Group | Passed |
| :--- | :---: |
| I | 39 / 39 |
| M, Zmmul | 12 / 12 |
| Zaamo, Zalrsc | 11 / 11 |
| Zca | 26 / 26 |
| Zicsr, Zicntr, Zifencei | 9 / 9 |
| Exceptions | 7 / 7 |
| Machine-mode CSRs and trap return (Sm) | 29 / 29 |
| Interrupts | 12 / 12 |
| **Total** | **145 / 145** |

Setup: [verif/](verif/). Full result: [verif/results/verification_983c88f.txt](verif/results/verification_983c88f.txt).

## 4. Random lockstep

Random programs run at the same time on the RTL and on an independently written instruction-set
model. Every retired instruction is compared: address, register result and memory writes, in both
lanes. The programs contain compressed code, misaligned accesses, atomics, traps, CSR accesses,
reserved encodings and self-modifying code with `FENCE.I`.

| Run | Instructions | Traps | Pairs | Debug halts | Mismatches |
| :--- | ---: | ---: | ---: | ---: | :---: |
| Seeds 100000 to 100999 | 2,000,119 | 37,586 | 231,192 | 0 | 0 |
| Seeds 300000 to 300299 | 600,032 | 11,183 | 69,643 | 19,460 | 0 |

## 5. Upstream riscv-tests

76 of 78 pass (`rv32ui`, `rv32um`, `rv32ua`, `rv32uc`, `rv32mi`).

| Test | Reason |
| :--- | :--- |
| `rv32mi/breakpoint` | Tests trigger registers, which this core does not have |
| `rv32mi/pmpaddr` | Tests physical memory protection, which this core does not have |

## 6. Benchmarks on the board

Digilent Arty A7-100T at 25 MHz, code and data in on-chip block RAM, xPack GCC 14.2.0, `-march=rv32im_zicsr`.
CoreMark uses the unmodified EEMBC sources. Dhrystone 2.1 is built without inlining.

| Benchmark | Run | Cycles | Time from cycles | Time measured by the PC | Score |
| :--- | :--- | ---: | ---: | ---: | :--- |
| CoreMark 1.0 | 1,250 iterations, CRCs correct | 267,336,718 | 10.69 s | 10.70 s | **4.675 CoreMark/MHz** (116.9 CoreMark) |
| Dhrystone 2.1 | 500,000 runs | 153,000,024 | 6.12 s | 6.11 s | **1.859 DMIPS/MHz** (46.5 DMIPS) |

The time measured by the PC is the interval between the UART lines printed at the start and at the
end of the run.

**Memory timing.** The core expects instruction and data words in the same cycle as the address.
The board design meets this with block RAMs that read on the falling clock edge. The scores hold for
such a memory; a memory that answers one cycle later would need a changed core and give other scores.

**Compiler options.** CoreMark: `-O3 -funroll-all-loops -finline-limit=10000 --param max-inline-insns-auto=200 -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`. Dhrystone: `-O3 -fno-inline -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`.

Earlier versions of this report gave 3.78 CoreMark/MHz and 1.478 DMIPS/MHz. Those programs were
built with GCC 13.2.0 at `-O2` and, for Dhrystone, with byte-by-byte string functions. With the old
options the RTL gives 3.85 CoreMark/MHz, and with the old options and string functions 1.38
DMIPS/MHz (simulation, GCC 14.2.0). The difference comes from the software, not from the core.

Logs: [fpga/arty_bench/results/](fpga/arty_bench/results/).

## 7. FPGA implementation

AMD Vivado 2023.2, `xc7a100tcsg324-1`, after place and route, timing met: worst setup slack
+0.025 ns, worst hold slack +0.075 ns at 25 MHz. Core only:

| Resource | Used |
| :--- | ---: |
| LUTs | 10,088 (9,986 logic, 102 memory) |
| Registers | 2,813 |
| DSP blocks | 12 |
| Block RAM | 0 |

## 8. Reproducing the results

```bash
./run_tests.sh                                  # section 2, needs Verilator and a RISC-V GCC
fpga/arty_bench/bench.sh -f 25                 # CoreMark on the board
fpga/arty_bench/bench.sh -b dhrystone -f 25    # Dhrystone on the board
```

The architecture tests are described in [verif/README.md](verif/README.md).
