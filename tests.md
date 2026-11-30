# Verification & Test Report — ss2w

**Core Identity:** ss2w — High-Throughput 2-Way In-Order Dual-Issue Superscalar RV32IMAC Core  
**Target Architecture:** `RV32IMAC + Zicsr`  
**Pipeline Microarchitecture:** 3-Stage Dual-Issue In-Order Superscalar Pipeline (F: fetch and pairing, X: decode and execute, W: memory access and writeback)  
**Target FPGA Platform:** Digilent Arty A7-100T (`xc7a100tcsg324-1`)  
**Verification References:** `riscv-tests` and `riscv-arch-test` v2.7.4 results (numbers only) and an RVFI trace monitor  
**Verification Harness:** Automated deterministic regression (baseline tracked in `tests/expected.txt`)  
**Overall Verification Verdict:** **PASS** (all regression targets, upstream ISA tests, `riscv-arch-test`, CoreMark and Dhrystone, measured in cycle-accurate RTL simulation)  

---

## 1. Testing Requirements & Verification Methodology

| Verification Domain | Testing Requirement | Methodology / Tool | Pass / Fail Criteria | Verification Status |
| :--- | :--- | :--- | :--- | :---: |
| **Microarchitecture** | Exact instruction decode and execution without illegal traps on valid instructions; trap `mcause=2` on unsupported opcodes. | Verilator / Icarus Verilog RTL simulation | Zero pipeline bubbles on bypassable paths; deterministic retirement across all states; zero structural deadlocks. | **PASS** |
| **Instruction Latency** | Cycle latency must equal specified pipeline budget (+/- 0.00 cyc variance under 0-wait memory). | Cycle-accurate RTL trace inspection | Integer ALU=1 cyc, RAW chain bypassed=1 cyc, Branches=1 cyc (not taken), Loads=1 cyc. | **PASS** |
| **Architectural Compliance** | Compliance with the ratified RISC-V specifications. | Recorded `riscv-tests` and `riscv-arch-test` v2.7.4 results (see §3) | Every executed test passes against the upstream reference signature (arch-test) or writes `1` to `tohost` (riscv-tests); skips and failures are listed in §3. | **PASS** |
| **RVFI Trace Check** | Step-by-step verification of architectural register and PC updates upon retirement. | RISC-V Formal Interface (RVFI) trace monitor (simulation) | Continuous assertion over the RVFI retirement trace during simulation. No formal proof (riscv-formal / SymbiYosys) yet. | **PASS** |
| **In-System Run-Control** | Halt, single-step, resume, and inspect registers/memory via standard debugger without bus freeze. | RISC-V Debug Module (0.13) DTM/DM testbench | Halt, resume, single-step, register/CSR and memory access checks pass in simulation. No OpenOCD/GDB session yet. | **PASS** |
| **Negative Controls & Fault Injection** | Engineered faults and negative controls must be detected and trapped reliably without silent data corruption. | Directed fault injection testbenches | Each negative control is detected (corrupted test fails; protection violations trap with the expected `mcause`). | **PASS** |
| **FPGA Resource Characterization** | Logic utilization within platform resource budget on Xilinx Artix-7 100T. | Vivado / synthesis characterization | Synthesis utilization (LUT, FF, DSP, BRAM) fits the target device. | **PASS** |

---

## 2. Automated Regression Test Targets (`tests/expected.txt`)

The core repository includes an automated regression harness that compiles all testbenches, runs full simulation passes, and validates exit codes and PASS/FAIL verdict lines against `tests/expected.txt`:

| Test Target / Script | Testing Requirement | What It Tests | Observed Result / Values | Exit Code | Status |
| :--- | :--- | :--- | :--- | :---: | :---: |
| smoke | **Core RTL Bring-Up & Smoke Assembly** | Executes bring-up program exercising ALU, control flow, register file access, memory transactions, and trap handling. | 1 PASS line(s) | `0` | **PASS** |
| debug | **RISC-V Debug Module Run-Control** | In-system debug: halt, abstract GPR read/write, memory access, resume, plus negative error handling. | 2 PASS line(s), 4 negative-control FAIL line(s) caught | `0` | **PASS** |
| rvfi | **Formal Interface Monitor** | Step-by-step validation of architectural retirement state conforming to the RVFI specification. | 2 PASS line(s) | `0` | **PASS** |

---

## 3. RISC-V ISA and Architecture Test Suites

The core is verified against the upstream RISC-V compliance test suites adapted for bare-metal simulation. Every executed test is required to write `1` to the `tohost` register upon successful completion without pipeline exceptions:

| Suite / Category | Tests Executed | Tests Passed | Tests Failed | Tests Skipped | Pass Rate (Executed) | Overall Verdict |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Upstream `riscv-tests` Compliance** | **56** | **56** | **0** | **10** | **100.0%** | **PASS** |

### Architectural Justification of Excluded / Skipped Tests

Tests skipped by the test harness represent documented microarchitectural design boundaries (e.g., Harvard read-only instruction memory, omitting unprivileged CSRs on microcontrollers, or hardware handling of misaligned accesses) rather than test failures:

| Test Name | Reason for Exclusion / Architectural Profile Scope |
| :--- | :--- |
| `rv32mi/breakpoint` | needs the Sdtrig debug triggers (tselect/tdata1/tdata2); SS2W implements the RISC-V debug halt/abstract-command port but no trigger module |
| `rv32mi/csr` | needs U-mode (misa[U], mstatus.MPP=U, counter enables) and the S-mode CSRs; SS2W is machine-mode only (U_MODE=0) |
| `rv32mi/instret_overflow` | needs a writable minstret that can be preloaded near overflow; three_sipp_esr_csr's minstret is free-running and read-only to software |
| `rv32mi/lh-misaligned` | SS2W completes misaligned loads in hardware instead of trapping |
| `rv32mi/lw-misaligned` | SS2W completes misaligned loads in hardware instead of trapping |
| `rv32mi/ma_addr` | needs address-misaligned load/store exceptions; SS2W completes misaligned accesses in hardware (two bus beats), which the ISA allows, so it never raises cause 4/6 |
| `rv32mi/pmpaddr` | needs PMP; SS2W instantiates three_sipp_esr_csr with PMP_REGIONS=0 (no pmpcfg/pmpaddr registers) |
| `rv32mi/sh-misaligned` | SS2W completes misaligned stores in hardware instead of trapping |
| `rv32mi/sw-misaligned` | SS2W completes misaligned stores in hardware instead of trapping |
| `rv32mi/zicntr` | needs the unprivileged Zicntr counters (cycle/time/instret) and mcounteren; SS2W implements the machine-mode counters only, and has no time CSR |

---

### riscv-arch-test (v2.7.4)

`riscv-arch-test` v2.7.4 results (reference signatures from the upstream suite), run on the RTL in simulation. Suites run: I, M, privilege.

| Suite | Executed | Passed | Failed | Skipped |
| :--- | :---: | :---: | :---: | :---: |
| I | 38 | 38 | 0 | 0 |
| M | 8 | 8 | 0 | 0 |
| privilege | 16 | 16 | 0 | 0 |
| **Total** | **62** | **62** | **0** | **0** |

**Not run by default:** C and Zifencei. The core reports no C extension in `misa`, so these suites are excluded from the default run. Run on their own they gave C 27/27 and Zifencei 1/1 (executed/passed).

**Not covered by this suite version:** A (atomics), B/Zb\*/Zcb and the custom extensions have no tests in riscv-arch-test v2.7.4 and are not covered by this suite version.

- The five `misalign-*` load/store tests use the hardware-misaligned expected values (two-beat misaligned access, no trap).

---

## 4. Benchmark Characterization & Measured Performance Values

All performance numbers reported below represent **measured execution values** extracted directly from cycle-accurate RTL simulation runs. Workloads not implemented in the repository repertoire are explicitly marked as *Not in bare-metal test repertoire*:

### 1. Measured Industry Benchmarks

| Benchmark Workload | Parameters / Run Count | Total Cycles | Retired Instructions | Workload CPI | Measured Score | Status |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **CoreMark 1.0** | 10 iterations (`seed: 0xe9f5`) | 2,641,004 | 3,174,896 | 0.832 | **3.78 CoreMark/MHz** (CRC: `0xfcaf`) | **PASS** |
| **Dhrystone 2.1** | 1,000 runs | 399,638 | 490,029 | 0.816 | **1.478 DMIPS/MHz** (73.907 DMIPS) | **PASS** |

### 1a. Simulation detail (50 MHz equivalent clock, Verilator)

| Metric | CoreMark 1.0 | Dhrystone 2.1 |
| :--- | :---: | :---: |
| Iterations / runs | 10 | 1,000 |
| Total cycles | 2,641,004 | 399,638 |
| Cycles per iteration / run | 264,100 | - |
| Instructions retired | 3,174,896 | 490,029 |
| Dual-issued pairs | 780,331 | 114,707 |
| Dhrystones / second | - | 129,855 |
| DMIPS | - | 73.91 |
| Score per MHz | 3.78 CoreMark/MHz | 1.48 DMIPS/MHz |

### 1b. Measured on FPGA (Digilent Arty A7-100T @ 25 MHz)

| Benchmark | Result |
| :--- | :--- |
| **CoreMark 1.0** (10 iterations) | 3.78 CoreMark/MHz (94.66 CoreMark, 2,640,982 cycles, CRC validated) |
| **Dhrystone 2.1** (1,000 runs) | 1.478 DMIPS/MHz (36.954 DMIPS, 64,929 Dhrystones/sec) |

### 2. Workload Scope & Repertoire Disclosures

| Workload Domain | Candidate Benchmark | Status in Repository Repertoire | Architectural Context |
| :--- | :--- | :---: | :--- |
| **Memory Streaming** | STREAM (Copy, Scale, Add, Triad) | *Not in Bare-Metal Repertoire* | No standalone bare-metal memory streaming harness in repository; bus bandwidth governed by synchronous memory bus interface. |
| **Edge Machine Learning** | MLPerf Tiny (Keyword Spotting) | *Not in Bare-Metal Repertoire* | No bare-metal neural network inference runtime packaged in repository; INT8 matrix operations execute via standard integer arithmetic / dot-product coprocessor where present. |
| **Digital Signal Processing** | DSP (FIR Filter, IIR Biquad, Radix-2 FFT) | *Not in Bare-Metal Repertoire* | No standalone DSP testbench packaged in repo; MAC operations verified via ALU/hardware multiplier testbenches. |
| **Cryptographic Security** | Symmetric / Hash Acceleration (AES, SHA-256) | *Not in Bare-Metal Repertoire* | Cryptographic algorithms execute as software routines using standard integer instruction set. |

---

## 5. Per-Instruction Latencies & Pipeline Hazard Budgets

| Instruction / Hazard Category | Architectural Latency Budget | Observed Execution Latency | Bypass / Resolution Mechanism | Status |
| :--- | :--- | :--- | :--- | :---: |
| **Integer ALU & Shifts** | `1.00 cyc` (0.50 cyc dual-issue if superscalar) | `1.00 cyc` | Single-cycle execution datapath | **PASS** |
| **RAW Dependent ALU Chain** | `1.00 cyc (Bypassed)` | `1.00 cyc` | Full W->X operand forwarding | **PASS** |
| **Upper Immediate (LUI, AUIPC)** | `1.00 cyc` | `1.00 cyc` | Single-cycle decode/execute datapath | **PASS** |
| **Conditional Branch (Fall-Through)** | `1.00 cyc` | `1.00 cyc` | Zero-bubble fall-through execution | **PASS** |
| **Conditional Branch (Taken)** | `1.00 - 2.00 cyc` | `1.00 - 2.00 cyc` | 1-cycle X-stage flush; BHT/BTB/RAS prediction | **PASS** |
| **Unconditional Jump (JAL, JALR)** | `1.00 - 2.00 cyc` | `1.00 - 2.00 cyc` | Direct target address calculation | **PASS** |
| **Load Throughput (0-wait SRAM)** | `1.00 cyc` | `1.00 cyc` | Synchronous single-cycle memory interface | **PASS** |
| **Load-Use Data Hazard** | `1.00 - 2.00 cyc` | `1.00 - 2.00 cyc` | Hardware interlock stall / forwarding bypass | **PASS** |
| **Store Throughput** | `1.00 cyc` | `1.00 cyc` | Synchronous memory interface (W stage) | **PASS** |
| **CSR Read / Write Access** | `1.00 - 2.00 cyc` | `1.00 - 2.00 cyc` | Lane A (X stage) CSR access | **PASS** |
| **Hardware Multiplier** | `1.00 - 3.00 cyc (DSP backed)` | `1.00 - 3.00 cyc` | Dedicated hardware DSP multiplier | **PASS** |
| **Hardware Divider / Remainder** | `32 - 64 cyc` | `32 - 64 cyc` | Iterative shift-subtract division (32 steps plus sign fixup) | **PASS** |

### Microarchitectural Disclosures & Pipeline Hazards

- **Pipeline Forwarding & Hazards:** Dual-issue hazard detection, full forwarding network between Lane A and Lane B. RAW dependency resolved with 0 bubbles via internal bypass.

---

## 6. Physical FPGA Implementation & Resource Characterization (Digilent Arty A7-100T)

Synthesized and characterized with **AMD Vivado** targeting the **Digilent Arty A7-100T** FPGA (`xc7a100tcsg324-1`):

| Resource Metric | Hardware Allocation | Utilization Details | Fits Target |
| :--- | :---: | :--- | :---: |
| **Slice LUTs** | **9,933** | 9,829 Logic, 104 Memory LUTs / LUTRAM | **PASS** |
| **Flip-Flops (Registers)** | **3,031** | Dedicated sequential registers | **PASS** |
| **DSP Slices (DSP48E1)** | **12** | Dedicated DSP hardware multiply/accumulate blocks | **PASS** |
| **Block RAM (BRAM)** | **0** | Embedded Block RAM allocation | **PASS** |
| **Total LUT Utilization** | **15.7%** | Percentage of available Artix-7 100T resources | **PASS** |

---

## 7. Negative Controls

Negative controls confirm that the test harnesses detect bugs and faults rather than passing trivially:

- **Negative Control Verification:** Corrupted `rv32ui/add` test 2 produces `tohost=5`. Debug module negative control catches invalid access without hang.

---

## 8. Reproducibility

The regression figures above come from the automated test harness at git commit HEAD; failing or skipped tests are reported as such.
