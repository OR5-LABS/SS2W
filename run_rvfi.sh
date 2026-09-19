#!/usr/bin/env bash
# Build & run the Chakra RVFI self-checking testbench (dual-channel superscalar).
# Compiles chakra with -DRISCV_FORMAL so the two RVFI channels are exposed, runs
# the smoke program, and prints the checker verdict. Pass 'neg' to run the
# negative control (deliberately corrupts the order expectation -> must FAIL).
#   ./run_rvfi.sh          # positive: expect RVFI: PASS
#   ./run_rvfi.sh neg      # negative control: expect RVFI: FAIL
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"; G=shared/gandiva/rtl
MODE="${1:-pos}"
mkdir -p sim programs/build
python programs/build_smoke.py
echo "Compiling (RISCV_FORMAL)..."
"$IVL" -g2012 -DRISCV_FORMAL -I "$G" -I rtl -o sim/tb_chakra_rvfi \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" "$G/gandiva_rvc.sv" \
  rtl/chakra_regfile.sv rtl/chakra_core.sv rtl/chakra_soc.sv tb/tb_chakra_rvfi.sv
if [[ "$MODE" == "neg" ]]; then
  echo "Running NEGATIVE CONTROL (expect RVFI: FAIL)..."
  "$VVP" sim/tb_chakra_rvfi +IMEM=programs/build/smoke.hex +CORRUPT=1
else
  echo "Running RVFI checker (expect RVFI: PASS)..."
  "$VVP" sim/tb_chakra_rvfi +IMEM=programs/build/smoke.hex
fi
