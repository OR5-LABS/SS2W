#!/usr/bin/env bash
# Build & run Chakra (dual-issue superscalar RV32IM). Usage: ./build.sh [sim|cosim|clean]
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"; G=shared/gandiva/rtl; ACTION="${1:-sim}"
if [[ "$ACTION" == "clean" ]]; then rm -rf sim programs/build *.vcd; echo Cleaned; exit 0; fi
mkdir -p sim programs/build
python programs/build_smoke.py
echo "Compiling..."
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_chakra \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" "$G/gandiva_rvc.sv" \
  rtl/chakra_regfile.sv rtl/chakra_core.sv rtl/chakra_soc.sv tb/tb_chakra.sv
echo "Running smoke..."
# The testbench ends with $finish, so vvp exits 0 even when the smoke program
# fails. Capture the run and require an explicit PASS verdict with no failure,
# timeout or simulator error line, so a broken core fails this script.
mkdir -p build/logs
SMOKE_LOG=build/logs/smoke.log
set +e
"$VVP" sim/tb_chakra +IMEM=programs/build/smoke.hex 2>&1 | tee "$SMOKE_LOG"
vvp_rc=${PIPESTATUS[0]}
set -e
if [[ "$vvp_rc" -ne 0 ]]; then
  echo "smoke: vvp exited $vvp_rc"; exit 1
fi
if ! grep -q '^\[TB\] PASS$' "$SMOKE_LOG"; then
  echo "smoke: no PASS verdict in $SMOKE_LOG"; exit 1
fi
if grep -qE '^\[TB\] (FAIL|TIMEOUT)|FATAL|MISMATCH|^ *ERROR' "$SMOKE_LOG"; then
  echo "smoke: failure reported in $SMOKE_LOG"; exit 1
fi
echo "smoke: verdict ok"
if [[ "$ACTION" == "cosim" ]]; then
  echo "Co-simulating against golden model..."
  VVP="$VVP" python shared/tools/cosim.py --hex programs/build/smoke.hex --sim sim/tb_chakra
fi
