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
"$VVP" sim/tb_chakra +IMEM=programs/build/smoke.hex
if [[ "$ACTION" == "cosim" ]]; then
  echo "Co-simulating against golden model..."
  VVP="$VVP" python shared/tools/cosim.py --hex programs/build/smoke.hex --sim sim/tb_chakra
fi
