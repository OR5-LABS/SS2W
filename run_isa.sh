#!/usr/bin/env bash
# run_isa.sh -- build & run the OFFICIAL riscv-tests on Chakra.
#
# Suites: rv32ui (base integer), rv32um (M extension) and rv32mi (machine-mode
# privileged), i.e. the RV32IM + Zicsr ISA this core claims. The vendored test
# sources are in third_party/compliance/riscv-tests (BSD, see its LICENSE);
# they are built against the riscv-tests "p" environment adapted to this core
# in third_party/compliance/env_p (image linked at 0x8000_0000, verdict written
# to the memory-mapped tohost register at 0x2000_0000) and run on
# tb/tb_chakra_isa.sv + tb/chakra_isa_soc.sv, which wrap the unmodified
# rtl/chakra_core.sv in a unified code+data RAM.
#
# Tests that cannot run on this core are listed in SKIP below with the reason
# and reported as SKIP -- never silently dropped.
#
# Usage: ./run_isa.sh [suite ...]       (default: rv32ui rv32um rv32mi)
# Prints per-test PASS/FAIL/SKIP and a total; exits non-zero on any failure.
set -uo pipefail
cd "$(dirname "$0")"
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="${GCC:-$TC/riscv-none-elf-gcc}"; OBJCOPY="${OBJCOPY:-$TC/riscv-none-elf-objcopy}"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"; PYTHON="${PYTHON:-python}"
G=shared/gandiva/rtl
CMP=third_party/compliance; ENV=$CMP/env_p
SUITES="${*:-rv32ui rv32um rv32mi}"
OUT=build/isa
mkdir -p "$OUT" sim

# test -> reason it cannot run on this core/harness (reported as SKIP).
# Every reason below is a property of Chakra (or of this harness), not of the
# test: none of them is a way to hide a failing test.
declare -A SKIP=(
  [rv32mi/breakpoint]="needs the Sdtrig debug triggers (tselect/tdata1/tdata2); Chakra implements the RISC-V debug halt/abstract-command port but no trigger module"
  [rv32mi/pmpaddr]="needs PMP; Chakra instantiates gandiva_csr with PMP_REGIONS=0 (no pmpcfg/pmpaddr registers)"
  [rv32mi/zicntr]="needs the unprivileged Zicntr counters (cycle/time/instret) and mcounteren; Chakra implements the machine-mode counters only, and has no time CSR"
  [rv32mi/instret_overflow]="needs a writable minstret that can be preloaded near overflow; gandiva_csr's minstret is free-running and read-only to software"
  [rv32mi/csr]="needs U-mode (misa[U], mstatus.MPP=U, counter enables) and the S-mode CSRs; Chakra is machine-mode only (U_MODE=0)"
  [rv32mi/ma_addr]="needs address-misaligned load/store exceptions; Chakra completes misaligned accesses in hardware (two bus beats), which the ISA allows, so it never raises cause 4/6"
  [rv32mi/lh-misaligned]="same as rv32mi/ma_addr: Chakra completes misaligned loads in hardware instead of trapping"
  [rv32mi/lw-misaligned]="same as rv32mi/ma_addr: Chakra completes misaligned loads in hardware instead of trapping"
  [rv32mi/sh-misaligned]="same as rv32mi/ma_addr: Chakra completes misaligned stores in hardware instead of trapping"
  [rv32mi/sw-misaligned]="same as rv32mi/ma_addr: Chakra completes misaligned stores in hardware instead of trapping"
)

echo "== Compiling tb_chakra_isa =="
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_chakra_isa \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" "$G/gandiva_csr.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_branch.sv" "$G/gandiva_rvc.sv" \
  rtl/chakra_regfile.sv rtl/chakra_core.sv tb/chakra_isa_soc.sv tb/tb_chakra_isa.sv \
  > "$OUT/compile.log" 2>&1
if [ ! -x sim/tb_chakra_isa ]; then
  echo "iverilog failed (see $OUT/compile.log)"; exit 1
fi

# build_one <suite> <test> <src> -> $OUT/<suite>-<test>.hex, or non-zero
build_one() {
  local d="$1" t="$2" src="$3"
  "$GCC" -march=rv32im_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles -static \
      -fno-pic -fvisibility=hidden -Wl,--no-relax \
      -I "$ENV" -I "$CMP/riscv-tests/isa/macros/scalar" -T "$ENV/link.ld" \
      "$src" -o "$OUT/$d-$t.elf" 2> "$OUT/$d-$t.cc.log" || return 1
  "$OBJCOPY" -O binary "$OUT/$d-$t.elf" "$OUT/$d-$t.bin" || return 1
  "$PYTHON" tools/bin2hex.py "$OUT/$d-$t.bin" "$OUT/$d-$t.hex" > /dev/null || return 1
}

pass=0; fail=0; skip=0; failed=""
for d in $SUITES; do
  for src in "$CMP/riscv-tests/isa/$d"/*.S; do
    [ -f "$src" ] || continue
    t=$(basename "$src" .S)
    if [ -n "${SKIP[$d/$t]+x}" ]; then
      printf "  %-20s SKIP (%s)\n" "$d/$t" "${SKIP[$d/$t]}"; skip=$((skip+1)); continue
    fi
    if ! build_one "$d" "$t" "$src"; then
      printf "  %-20s FAIL [build error, see %s]\n" "$d/$t" "$OUT/$d-$t.cc.log"
      fail=$((fail+1)); failed="$failed $d/$t"; continue
    fi
    res=$("$VVP" sim/tb_chakra_isa "+HEX=$OUT/$d-$t.hex" 2>&1); vrc=$?
    echo "$res" > "$OUT/$d-$t.sim.log"
    if [ "$vrc" -eq 0 ] && echo "$res" | grep -q '^ISA: PASS$'; then
      printf "  %-20s PASS\n" "$d/$t"; pass=$((pass+1))
    else
      why=$(echo "$res" | grep -oE '^ISA: (FAIL.*|TIMEOUT.*|FATAL.*)' | head -1)
      printf "  %-20s FAIL [%s; vvp exit %s]\n" "$d/$t" "${why:-no verdict}" "$vrc"
      fail=$((fail+1)); failed="$failed $d/$t"
    fi
  done
done
echo "==== ISA: $pass passed, $fail failed, $skip skipped of $((pass+fail+skip)) (p env) ===="

# Negative control: rv32ui/add with test 2's expected sum corrupted (0 -> 1)
# must be reported by the core as failing test 2 (tohost = (2<<1)|1 = 5). This
# proves the harness really executes the test bodies -- a broken environment
# that jumped straight to RVTEST_PASS would be caught here.
neg_ok=0
sed 's/TEST_RR_OP( 2,  add, 0x00000000, 0x00000000, 0x00000000 )/TEST_RR_OP( 2,  add, 0x00000001, 0x00000000, 0x00000000 )/' \
  "$CMP/riscv-tests/isa/rv64ui/add.S" > "$OUT/rv64ui-add-neg.S"
# the rv32ui wrapper includes ../rv64ui/<test>.S, so keep that layout
mkdir -p "$OUT/neg/rv64ui" "$OUT/neg/rv32ui"
cp "$OUT/rv64ui-add-neg.S" "$OUT/neg/rv64ui/add.S"
cp "$CMP/riscv-tests/isa/rv32ui/add.S" "$OUT/neg/rv32ui/add.S"
if ! cmp -s "$OUT/rv64ui-add-neg.S" "$CMP/riscv-tests/isa/rv64ui/add.S" &&
   build_one neg add "$OUT/neg/rv32ui/add.S"; then
  "$VVP" sim/tb_chakra_isa "+HEX=$OUT/neg-add.hex" > "$OUT/neg-add.sim.log" 2>&1
  grep -q '^ISA: FAIL (test 2)$' "$OUT/neg-add.sim.log" && neg_ok=1
fi
if [ $neg_ok = 1 ]; then
  echo "negative control (corrupted rv32ui/add test 2): correctly reported as failing test 2"
else
  echo "negative control UNEXPECTED: corrupted rv32ui/add was not reported as failing test 2"
  failed="$failed negative-control"
fi

if [ -n "$failed" ]; then echo "FAILED:$failed"; exit 1; fi
[ "$pass" -gt 0 ] || { echo "no tests ran"; exit 1; }
exit 0
