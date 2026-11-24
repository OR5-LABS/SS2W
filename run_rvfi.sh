#!/usr/bin/env bash
# Build & run the Chakra RVFI self-checking testbench (dual-channel superscalar).
set -euo pipefail
cd "$(dirname "$0")"
G=shared/three_sipp_esr/rtl
MODE="${1:-pos}"
PYTHON="${PYTHON:-python3}"
mkdir -p sim programs/build build/logs
"$PYTHON" programs/build_smoke.py
echo "Compiling (RISCV_FORMAL)..."
if [ ! -f sim/tb_chakra_rvfi ] || [ -n "$(find rtl/ tb/ shared/ -newer sim/tb_chakra_rvfi 2>/dev/null)" ]; then
  verilator --binary -j 0 -DRISCV_FORMAL \
    -Wno-fatal -Wno-BLKLOOPINIT -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    -I"$G" -Irtl \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_csr.sv" \
    "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_branch.sv" "$G/three_sipp_esr_rvc.sv" \
    rtl/chakra_regfile.sv rtl/chakra_core.sv rtl/chakra_soc.sv tb/tb_chakra_rvfi.sv \
    --top-module tb_chakra_rvfi --prefix Vtb_chakra_rvfi -o ../sim/tb_chakra_rvfi
fi
LOG=build/logs/rvfi-$MODE.log
set +e
if [[ "$MODE" == "neg" ]]; then
  echo "Running NEGATIVE CONTROL (expect RVFI: FAIL)..."
  ./sim/tb_chakra_rvfi +IMEM=programs/build/smoke.hex +CORRUPT=1 2>&1 | tee "$LOG"
else
  echo "Running RVFI checker (expect RVFI: PASS)..."
  ./sim/tb_chakra_rvfi +IMEM=programs/build/smoke.hex 2>&1 | tee "$LOG"
fi
sim_rc=${PIPESTATUS[0]}
set -e
if [[ "$sim_rc" -ne 0 ]]; then echo "rvfi: sim exited $sim_rc"; exit 1; fi
got=""
grep -q '^RVFI: PASS$' "$LOG" && got=pass
grep -q '^RVFI: FAIL' "$LOG" && got="${got:+$got+}fail"
if [[ "$MODE" == "neg" ]]; then expect=fail; else expect=pass; fi
if [[ "$got" != "$expect" ]]; then
  echo "rvfi: expected verdict '$expect', got '${got:-none}' (see $LOG)"; exit 1
fi
echo "rvfi: verdict ok ($expect, as designed)"
