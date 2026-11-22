# Verification Matrix & Test Status — Chakra

Full pass/fail results for the verification suites on **Chakra**. Verified against **Verilator 5.020** and **RISC-V GCC 13.2**. Regression tests are tracked in `tests/expected.txt` and verified via `./run_tests.sh`.

---

## Regression Test Suite

Run with `make test` or `./run_tests.sh`:

| Script | Exit | PASS lines | FAIL lines | Description | Status |
| :--- | :---: | :---: | :---: | :--- | :---: |
| `build.sh` | 0 | 1 | 0 | Verilator SoC smoke test (+IMEM=smoke.hex) | **PASS** |
| `run_debug.sh` | 0 | 2 | 4 | RISC-V Debug halt/read/write/resume + negative control + ebreak | **PASS** |
| `run_isa.sh` | 0 | 56 | 0 | Official riscv-tests (rv32ui, rv32um, rv32mi) + negative control | **PASS** |
| `run_rvfi.sh` | 0 | 2 | 0 | Dual-channel RVFI trace checker + negative control | **PASS** |

---

## Official RISC-V ISA Tests

Run with `make isa` or `./run_isa.sh`:

Vendored official [riscv-tests](https://github.com/riscv-software-src/riscv-tests) sources (`third_party/compliance/riscv-tests/`) compiled against `env_p` (`0x8000_0000` memory image, `0x2000_0000` tohost):

| Suite | Tests Passed | Tests Failed | Tests Skipped | Notes |
| :--- | :---: | :---: | :---: | :--- |
| **rv32ui** | **42** | 0 | 0 | Base integer instructions, `fence_i`, unaligned loads/stores |
| **rv32um** | **8** | 0 | 0 | Hardware multiply and divide (`mul`, `div`, `rem`) |
| **rv32mi** | **6** | 0 | 10 | Machine-mode privilege instructions |
| **Negative Control** | **1** | 0 | 0 | Corrupted `rv32ui/add` test 2 correctly fails |
| **Total** | **56 / 56** | **0** | **10** | **100% Pass Rate** |

### Skipped `rv32mi` Tests
Tests skipped due to targeted microarchitectural profile (documented in `run_isa.sh` SKIP table):
- `rv32mi/breakpoint`: Requires Sdtrig triggers (Chakra uses abstract debug port).
- `rv32mi/pmpaddr`: Chakra instantiates CSR module with `PMP_REGIONS=0`.
- `rv32mi/zicntr`: Unprivileged counter enables (Chakra is M-mode only).
- `rv32mi/instret_overflow`: Free-running read-only minstret.
- `rv32mi/csr`: Requires U/S privilege modes (Chakra is M-mode only).
- `rv32mi/{ma_addr, lh-misaligned, lw-misaligned, sh-misaligned, sw-misaligned}`: Chakra handles misaligned accesses directly in hardware across two beats without trapping.
