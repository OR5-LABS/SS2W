# Verification and test report: SS2W

SS2W is a dual-issue, in-order RV32IMAC core with Zicsr, Zifencei and Zicntr, machine mode only.
All results below belong to RTL commit `c5ac9bc`, where nothing else is stated. Simulator: Verilator 5.036.

## 1. Summary

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (`riscv-arch-test` `ff048d2`, Sail 0.17.1 reference), with interrupts | **145 / 145** |
| The same for the core built without interrupts (`IRQ_EN = 0`) | **145 / 145** |
| Random programs compared with Spike | 24,000,391 instructions, 0 differences |
| Debug halts at random moments | 370,720 halts, 0 failures |
| Upstream `riscv-tests` (`d11abcf`) | 76 / 78, the other two test features this core does not have |
| Repository regression (`run_tests.sh`) | 4 / 4 scripts, also with Verilator 5.020 and GCC 13.2 |
| Planted bugs | @PLANT@ |
| CoreMark and Dhrystone on the Arty A7-100T | validated, 5.285 CoreMark/MHz and 2.381 DMIPS/MHz at 110 MHz |

## 2. Repository regression

`run_tests.sh` compares the exit code and the number of PASS and FAIL lines of every script with
`tests/expected.txt`.

| Script | What it checks | PASS lines | Expected FAIL lines |
| :--- | :--- | :---: | :---: |
| `build.sh` | Smoke program: ALU, multiply and divide, branches, loads and stores, CSR access, one trap | 1 | 0 |
| `run_debug.sh` | Halt, register read and write, resume, `EBREAK` into debug mode, and a negative control that must fail | 2 | 4 |
| `run_rvfi.sh` | Consistency of the retirement trace of both lanes | 2 | 0 |
| `run_directed.sh` | One program for each defect found by the methods below, and interrupts | 15 | 0 |

The directed programs in `sw/directed/`:

| Program | Checks |
| :--- | :--- |
| `md_after_misaligned` | A multiply or divide right after a misaligned load uses the complete value |
| `reserved_op` | Reserved encodings trap, alone and as the second instruction of a pair; also `ECALL`, `EBREAK`, `MRET` and `WFI` with a register field that is not zero |
| `irq` | Timer, software and external interrupt: masking, cause, priority, and 200 interrupts in a loop with an exact result |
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

## 4. Comparison with Spike

Random programs run at the same time on the RTL and on Spike (`7d673bd`), the RISC-V reference
simulator. Every retired instruction of both lanes is compared: address, encoding, trap, register
result, stored words, next address; after every cycle also seven CSRs and `minstret`. The programs
contain compressed code, misaligned accesses, atomics, traps, CSR accesses, interrupts, encodings
that do not exist, self-modifying code with `FENCE.I`, and values that are used directly after
they are produced, for every unit and both lanes.

| Run | Memory | Instructions | Differences |
| :--- | :--- | ---: | :---: |
| Seeds 1000000 to 1001199 | answers at once | 12,000,204 | 0 |
| Seeds 2000000 to 2001199 | random wait states | 12,000,187 | 0 |

An `SC.W` after another store of the same hart may fail in the core and succeed in Spike; the
specification allows both, and the bench counts these cases.

Spike has no debug halts. `halt_stress` with 400 patterns of halts (370,720 halts) shows that none
drops or repeats an instruction.

## 5. Upstream riscv-tests

76 of 78 pass (`rv32ui`, `rv32um`, `rv32ua`, `rv32uc`, `rv32mi`).

| Test | Reason |
| :--- | :--- |
| `rv32mi/breakpoint` | Tests trigger registers, which this core does not have |
| `rv32mi/pmpaddr` | Tests physical memory protection, which this core does not have |

## 6. Benchmarks on the board

Digilent Arty A7-100T at 110 MHz, code and data in on-chip block RAM, xPack GCC 14.2.0, `-march=rv32im_zicsr`.
CoreMark uses the unmodified EEMBC sources. Dhrystone 2.1 is built without inlining.

| Benchmark | Run | Cycles | Time from cycles | Time measured by the PC | Score |
| :--- | :--- | ---: | ---: | ---: | :--- |
| CoreMark 1.0 | 7,700 iterations, CRCs correct | 1,456,789,987 | 13.24 s | 13.23 s | **5.285 CoreMark/MHz** (581.4 CoreMark) |
| Dhrystone 2.1 | 2,200,000 runs | 525,800,151 | 4.78 s | 4.78 s | **2.381 DMIPS/MHz** (261.9 DMIPS) |

The time measured by the PC is the interval between the UART lines printed at the start and at the
end of the run.

**Compiler options.** CoreMark: `-O3 -funroll-all-loops -finline-limit=10000 --param max-inline-insns-auto=200 -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`. Dhrystone: `-O3 -fno-inline -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`.

The earlier core with three stages reached 4.675 CoreMark/MHz and 1.859 DMIPS/MHz at 25 MHz with the same programs.

Logs: [fpga/arty_bench/results/](fpga/arty_bench/results/).

## 7. FPGA implementation

AMD Vivado 2023.2, `xc7a100tcsg324-1`, after place and route, timing met: worst setup slack
+0.135 ns, worst hold slack +0.035 ns at 110 MHz. Core only:

| Resource | Used |
| :--- | ---: |
| LUTs | 8,361 (8,141 logic, 220 memory) |
| Registers | 3,347 |
| DSP blocks | 4 |
| Block RAM | 2 x 36 Kbit, 2 x 18 Kbit |

## 8. Reproducing the results

```bash
./run_tests.sh                                  # section 2, needs Verilator and a RISC-V GCC
fpga/arty_bench/bench.sh -f 110                # CoreMark on the board
fpga/arty_bench/bench.sh -b dhrystone -f 110   # Dhrystone on the board
```

The architecture tests are described in [verif/README.md](verif/README.md).
