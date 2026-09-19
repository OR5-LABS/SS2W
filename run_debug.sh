#!/usr/bin/env bash
# Build & run the Chakra RISC-V Debug-Module testbench (-DRISCV_DEBUG).
# Runs the positive test (halt+read+write+resume), the negative control and the
# ebreak-to-debug test. Each phase's verdict is checked, so this script exits
# non-zero if a phase that must pass fails, OR if the negative control (which
# deliberately skips the debug write) stops failing.
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"; G=shared/gandiva/rtl
mkdir -p sim build/logs
echo "Compiling (RISCV_DEBUG)..."
"$IVL" -g2012 -DRISCV_DEBUG -I "$G" -I rtl -o sim/tb_chakra_debug \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" "$G/gandiva_rvc.sv" \
  rtl/chakra_regfile.sv rtl/chakra_core.sv tb/tb_chakra_debug.sv

status=0
# run_phase <log-name> <expect: pass|fail> <vvp plusargs...>
# The testbench always ends with $finish (vvp exit 0), so the verdict line is
# what decides: "DEBUG: PASS" for a phase that must pass, "DEBUG: FAIL" for the
# negative control. Anything else (no verdict, a timeout) is a failure too.
run_phase() {
  local name="$1" expect="$2"; shift 2
  local log="build/logs/debug-$name.log"
  set +e
  "$VVP" sim/tb_chakra_debug "$@" 2>&1 | tee "$log"
  local rc=${PIPESTATUS[0]}
  set -e
  if [[ "$rc" -ne 0 ]]; then echo "  [$name] vvp exited $rc"; status=1; return; fi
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
# The control must fail for the intended reason: the final memory check sees the
# original x1 because the debug write was skipped.
if ! grep -q 'FAIL mem\[x4\] == debug-written x1' build/logs/debug-negative.log; then
  echo "  [negative] control did not fail on the expected memory check"; status=1
fi

echo "==== EBREAK-to-debug (dcsr.ebreakm; cause=1; dpc=ebreak PC) ===="
run_phase ebreak pass +EBRK=1

exit $status
