#!/usr/bin/env bash
# Build & run the Chakra RISC-V Debug-Module testbench (-DRISCV_DEBUG).
# Runs the positive test (halt+read+write+resume) and the negative control.
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"; G=shared/gandiva/rtl
mkdir -p sim
echo "Compiling (RISCV_DEBUG)..."
"$IVL" -g2012 -DRISCV_DEBUG -I "$G" -I rtl -o sim/tb_chakra_debug \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" "$G/gandiva_rvc.sv" \
  rtl/chakra_regfile.sv rtl/chakra_core.sv tb/tb_chakra_debug.sv

echo "==== POSITIVE (halt + read + write + resume) ===="
"$VVP" sim/tb_chakra_debug

echo "==== NEGATIVE CONTROL (skip debug write => must FAIL) ===="
"$VVP" sim/tb_chakra_debug +NEG=1

echo "==== EBREAK-to-debug (dcsr.ebreakm; cause=1; dpc=ebreak PC) ===="
"$VVP" sim/tb_chakra_debug +EBRK=1
