# Dhrystone 2.1 Benchmark for Three-SIPP-EN

This directory contains the Dhrystone 2.1 benchmark ported to the **Three-SIPP-EN** SmartNIC / packet-plane RV32IM processor.

## Port Details
- **Architecture**: RV32IM
- **Memory Map**:
  - IMEM: 32 KiB at `0x00000000`
  - DRAM: 32 KiB at `0x80000000`
  - Tohost: `0x20000000`
  - UART Console: `0x10000000`
- **Timing**:
  Three-SIPP-EN has no CSRs and no CLINT timer. Timing is handled synthetically in `dhry_port.c` via `read_mtime()` to avoid divide-by-zero during reporting.
- **Console Output**: Characters written to `0x10000000` are captured by the testbench (`tb_chakra.sv`) and printed to stdout.

## Running Dhrystone

Run with default (1000 runs):
```bash
./run_dhrystone.sh
```

Or specify the number of runs:
```bash
./run_dhrystone.sh 500
```
