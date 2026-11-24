#!/usr/bin/env bash
# Build & run the Chakra RISC-V Debug-Module testbench (-DRISCV_DEBUG) under Verilator.
set -euo pipefail
cd "$(dirname "$0")"
G=shared/three_sipp_esr/rtl
mkdir -p sim build/logs
echo "Compiling (RISCV_DEBUG)..."
if [ ! -f sim/tb_chakra_debug ] || [ -n "$(find rtl/ tb/ shared/ -newer sim/tb_chakra_debug 2>/dev/null)" ]; then
  verilator --binary -j 0 -DRISCV_DEBUG \
    -Wno-fatal -Wno-BLKLOOPINIT -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    -I"$G" -Irtl \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_csr.sv" \
    "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_branch.sv" "$G/three_sipp_esr_rvc.sv" \
    rtl/chakra_regfile.sv rtl/chakra_core.sv tb/tb_chakra_debug.sv \
    --top-module tb_chakra_debug --prefix Vtb_chakra_debug -o ../sim/tb_chakra_debug
fi

status=0
run_phase() {
  local name="$1" expect="$2"; shift 2
  local log="build/logs/debug-$name.log"
  set +e
  ./sim/tb_chakra_debug "$@" 2>&1 | tee "$log"
  local rc=${PIPESTATUS[0]}
  set -e
  if [[ "$rc" -ne 0 ]]; then echo "  [$name] sim exited $rc"; status=1; return; fi
  local got=""
  grep -q '^DEBUG: PASS$' "$log" && got=pass
  grep -q '^DEBUG: FAIL' "$log" && got="${got:+$got+}fail"
  if [[ "$got" != "$expect" ]]; then
    echo "  [$name] expected verdict '$expect', got '${got:-none}' (see $log)"
    status=1
  else
    echo "  [$name] verdict ok ($expect, as designed)"
  fi
}

echo "==== POSITIVE (halt + read + write + resume) ===="
run_phase positive pass

echo "==== NEGATIVE CONTROL (skip debug write => must FAIL) ===="
run_phase negative fail +NEG=1
if ! grep -q 'FAIL mem\[x4\] == debug-written x1' build/logs/debug-negative.log; then
  echo "  [negative] control did not fail on the expected memory check"; status=1
fi

echo "==== EBREAK-to-debug (dcsr.ebreakm; cause=1; dpc=ebreak PC) ===="
run_phase ebreak pass +EBRK=1

exit $status
