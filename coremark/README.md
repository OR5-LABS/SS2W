# CoreMark for Three-SIPP-EN

This directory contains the CoreMark benchmark ported to the **Three-SIPP-EN** SmartNIC / packet-plane RV32IM processor.

## Port Details
- **Architecture**: RV32IM
- **Memory Map**:
  - IMEM: 32 KiB at `0x00000000`
  - DRAM: 32 KiB at `0x80000000`
  - Tohost: `0x20000000`
  - UART Console: `0x10000000`
- **Timing**:
  Three-SIPP-EN is a streamlined packet-plane core without CSRs or a CLINT timer. Timing is handled synthetically in `core_portme.c` to satisfy the CoreMark reporting requirements without divide-by-zero.
- **Console Output**: Characters written to `0x10000000` are captured by the testbench (`tb_chakra.sv`) and printed to stdout.

## Running CoreMark

To run 10 iterations:
```bash
./run_coremark_10.sh
```

To run 1000 iterations:
```bash
./run_coremark.sh
```
