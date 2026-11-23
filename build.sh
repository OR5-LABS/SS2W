#!/usr/bin/env bash
# Build & run Chakra (dual-issue superscalar RV32IM). Usage: ./build.sh [sim|clean]
set -euo pipefail
cd "$(dirname "$0")"
G=shared/three_sipp_esr/rtl; ACTION="${1:-sim}"
PYTHON="${PYTHON:-python3}"
if [[ "$ACTION" == "clean" ]]; then rm -rf sim obj_dir programs/build build/logs *.vcd; echo Cleaned; exit 0; fi
mkdir -p sim programs/build build/logs
"$PYTHON" programs/build_smoke.py
echo "Compiling with Verilator..."
if [ ! -f sim/tb_chakra ] || [ -n "$(find rtl/ tb/ shared/ -newer sim/tb_chakra 2>/dev/null)" ]; then
  verilator --binary -j 0 \
    -Wno-fatal -Wno-BLKLOOPINIT -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    -I"$G" -Irtl \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_csr.sv" \
    "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_branch.sv" "$G/three_sipp_esr_rvc.sv" \
    rtl/chakra_regfile.sv rtl/chakra_core.sv rtl/chakra_soc.sv tb/tb_chakra.sv \
    --top-module tb_chakra --prefix Vtb_chakra -o ../sim/tb_chakra
fi
echo "Running smoke..."
SMOKE_LOG=build/logs/smoke.log
set +e
./sim/tb_chakra +IMEM=programs/build/smoke.hex 2>&1 | tee "$SMOKE_LOG"
sim_rc=${PIPESTATUS[0]}
set -e
if [[ "$sim_rc" -ne 0 ]]; then
  echo "smoke: sim exited $sim_rc"; exit 1
fi
if ! grep -q '^\[TB\] PASS$' "$SMOKE_LOG"; then
  echo "smoke: no PASS verdict in $SMOKE_LOG"; exit 1
fi
if grep -qE '^\[TB\] (FAIL|TIMEOUT)|FATAL|MISMATCH|^ *ERROR' "$SMOKE_LOG"; then
  echo "smoke: failure reported in $SMOKE_LOG"; exit 1
fi
echo "smoke: verdict ok"
