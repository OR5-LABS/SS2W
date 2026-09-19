#!/usr/bin/env bash
# Build & run the Chakra RVFI self-checking testbench (dual-channel superscalar).
# Compiles chakra with -DRISCV_FORMAL so the two RVFI channels are exposed, runs
# the smoke program, and checks the checker verdict. Pass 'neg' to run the
# negative control (deliberately corrupts the order expectation -> must FAIL).
#   ./run_rvfi.sh          # positive: expect RVFI: PASS
#   ./run_rvfi.sh neg      # negative control: expect RVFI: FAIL
# Either way the script exits non-zero unless the expected verdict is produced,
# so a silent $finish, a timeout or a missing verdict is a failure.
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"; G=shared/gandiva/rtl
MODE="${1:-pos}"
mkdir -p sim programs/build build/logs
python programs/build_smoke.py
echo "Compiling (RISCV_FORMAL)..."
"$IVL" -g2012 -DRISCV_FORMAL -I "$G" -I rtl -o sim/tb_chakra_rvfi \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" "$G/gandiva_rvc.sv" \
  rtl/chakra_regfile.sv rtl/chakra_core.sv rtl/chakra_soc.sv tb/tb_chakra_rvfi.sv
LOG=build/logs/rvfi-$MODE.log
set +e
if [[ "$MODE" == "neg" ]]; then
  echo "Running NEGATIVE CONTROL (expect RVFI: FAIL)..."
  "$VVP" sim/tb_chakra_rvfi +IMEM=programs/build/smoke.hex +CORRUPT=1 2>&1 | tee "$LOG"
else
  echo "Running RVFI checker (expect RVFI: PASS)..."
  "$VVP" sim/tb_chakra_rvfi +IMEM=programs/build/smoke.hex 2>&1 | tee "$LOG"
fi
vvp_rc=${PIPESTATUS[0]}
set -e
if [[ "$vvp_rc" -ne 0 ]]; then echo "rvfi: vvp exited $vvp_rc"; exit 1; fi
got=""
grep -q '^RVFI: PASS$' "$LOG" && got=pass
grep -q '^RVFI: FAIL' "$LOG" && got="${got:+$got+}fail"
if [[ "$MODE" == "neg" ]]; then expect=fail; else expect=pass; fi
if [[ "$got" != "$expect" ]]; then
  echo "rvfi: expected verdict '$expect', got '${got:-none}' (see $LOG)"; exit 1
fi
echo "rvfi: verdict ok ($expect, as designed)"
