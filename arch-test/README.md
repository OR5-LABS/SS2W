# SS2W architecture tests (riscv-arch-test 2.7.4)

Runs the official RISC-V Architecture Test suite (tag 2.7.4, in-repo reference
signatures) on the SS2W RTL under Verilator.

    ./build.sh arch          # build tb_ss2w_arch and run the suites
    make arch                # same
    make -C arch-test test   # same, via arch-test/Makefile

The suite is cloned on demand (`git clone --branch 2.7.4`) into
`arch-test/riscv-arch-test`; the local checkout and the `riscv-test-suite` /
`riscv-test-env` links are gitignored. A local checkout can be linked in place
of the clone: `ln -s <path-to-riscv-arch-test> arch-test/riscv-arch-test`.

Target files (`target/ss2w/`): `model_test.h`, `link.ld`, `entry.S`. Memory is
one 2 MB RAM at 0x0 (reset PC 0), tohost at 0x2000_0000; the testbench
`tb/tb_ss2w_arch.sv` dumps the signature on the tohost write.

## Suites

| Suite      | Run by default | Notes |
|------------|----------------|-------|
| I          | yes | |
| M          | yes | |
| privilege  | yes | ebreak, ecall, misaligned branches/jumps/loads/stores |
| C          | no  | misa advertises RV32IM only (no C); passes when selected (shared expander) |
| Zifencei   | no  | not in the documented ISA; fence.i flushes the pipeline and passes when selected |

Not covered by suite version 2.7.4: A (atomics), B/Zb*, RV32 F. SS2W has no
F/D/K, so the F and K suites are not applicable.

## Deviations

- Misaligned loads/stores: SS2W completes them in hardware (two bus beats)
  instead of trapping. For `misalign-{lw,lh,lhu,sh,sw}-01` the runner accepts
  the architecturally expected no-trap signature (`HW_MISALIGNED_GOLDEN` in
  `run_arch_test.py`) instead of the upstream trap-based reference; such
  passes are labelled `(HW misaligned golden)` in the output.

## Known failures

None. `privilege/ebreak` and `C/cebreak-01` now pass (mtval = address of the
ebreak); `C/clui-01` passes (`c.lui x0, nzimm` executes as a HINT NOP) and
`Zifencei/Fencei` passes (FENCE.I redirects to pc+4).
