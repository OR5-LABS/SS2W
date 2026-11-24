#!/usr/bin/env bash
# run_isa.sh -- build & run the OFFICIAL riscv-tests on Chakra under Verilator.
set -uo pipefail
cd "$(dirname "$0")"

if [ -n "${RISCV_TC:-}" ]; then
  if [ -d "${RISCV_TC}/bin" ]; then
    export RISCV_TC="${RISCV_TC}/bin"
  fi
  export PATH="${RISCV_TC}:${PATH}"
fi
PFX="${RISCV_TC:+$RISCV_TC/}"

if [ -z "${GCC:-}" ]; then
  for tuple in riscv-none-elf riscv32-unknown-elf riscv64-unknown-elf riscv-elf riscv64-elf; do
    if command -v "${PFX}${tuple}-gcc" &>/dev/null; then
      GCC="${PFX}${tuple}-gcc"
      OBJCOPY="${OBJCOPY:-${PFX}${tuple}-objcopy}"
      break
    fi
  done
fi
GCC="${GCC:-${PFX}riscv64-unknown-elf-gcc}"
OBJCOPY="${OBJCOPY:-${PFX}riscv64-unknown-elf-objcopy}"
PYTHON="${PYTHON:-python3}"
G=shared/three_sipp_esr/rtl
CMP=third_party/compliance; ENV=$CMP/env_p
SUITES="${*:-rv32ui rv32um rv32mi}"
OUT=build/isa
mkdir -p "$OUT" sim

declare -A SKIP=(
  [rv32mi/breakpoint]="needs the Sdtrig debug triggers (tselect/tdata1/tdata2); Chakra implements the RISC-V debug halt/abstract-command port but no trigger module"
  [rv32mi/pmpaddr]="needs PMP; Chakra instantiates three_sipp_esr_csr with PMP_REGIONS=0 (no pmpcfg/pmpaddr registers)"
  [rv32mi/zicntr]="needs the unprivileged Zicntr counters (cycle/time/instret) and mcounteren; Chakra implements the machine-mode counters only, and has no time CSR"
  [rv32mi/instret_overflow]="needs a writable minstret that can be preloaded near overflow; three_sipp_esr_csr's minstret is free-running and read-only to software"
  [rv32mi/csr]="needs U-mode (misa[U], mstatus.MPP=U, counter enables) and the S-mode CSRs; Chakra is machine-mode only (U_MODE=0)"
  [rv32mi/ma_addr]="needs address-misaligned load/store exceptions; Chakra completes misaligned accesses in hardware (two bus beats), which the ISA allows, so it never raises cause 4/6"
  [rv32mi/lh-misaligned]="same as rv32mi/ma_addr: Chakra completes misaligned loads in hardware instead of trapping"
  [rv32mi/lw-misaligned]="same as rv32mi/ma_addr: Chakra completes misaligned loads in hardware instead of trapping"
  [rv32mi/sh-misaligned]="same as rv32mi/ma_addr: Chakra completes misaligned stores in hardware instead of trapping"
  [rv32mi/sw-misaligned]="same as rv32mi/ma_addr: Chakra completes misaligned stores in hardware instead of trapping"
)

echo "== Compiling tb_chakra_isa with Verilator =="
if [ ! -f sim/tb_chakra_isa ] || [ -n "$(find rtl/ tb/ shared/ -newer sim/tb_chakra_isa 2>/dev/null)" ]; then
  verilator --binary -j 0 \
    -Wno-fatal -Wno-BLKLOOPINIT -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    -I"$G" -Irtl \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_csr.sv" \
    "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_branch.sv" "$G/three_sipp_esr_rvc.sv" \
    rtl/chakra_regfile.sv rtl/chakra_core.sv tb/chakra_isa_soc.sv tb/tb_chakra_isa.sv \
    --top-module tb_chakra_isa --prefix Vtb_chakra_isa -o ../sim/tb_chakra_isa \
    > "$OUT/compile.log" 2>&1
  if [ ! -x sim/tb_chakra_isa ]; then
    echo "verilator failed (see $OUT/compile.log)"; exit 1
  fi
fi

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
    res=$(./sim/tb_chakra_isa "+HEX=$OUT/$d-$t.hex" 2>&1); vrc=$?
    echo "$res" > "$OUT/$d-$t.sim.log"
    if [ "$vrc" -eq 0 ] && echo "$res" | grep -q '^ISA: PASS$'; then
      printf "  %-20s PASS\n" "$d/$t"; pass=$((pass+1))
    else
      why=$(echo "$res" | grep -oE '^ISA: (FAIL.*|TIMEOUT.*|FATAL.*)' | head -1)
      printf "  %-20s FAIL [%s; sim exit %s]\n" "$d/$t" "${why:-no verdict}" "$vrc"
      fail=$((fail+1)); failed="$failed $d/$t"
    fi
  done
done
echo "==== ISA: $pass passed, $fail failed, $skip skipped of $((pass+fail+skip)) (p env) ===="

neg_ok=0
sed 's/TEST_RR_OP( 2,  add, 0x00000000, 0x00000000, 0x00000000 )/TEST_RR_OP( 2,  add, 0x00000001, 0x00000000, 0x00000000 )/' \
  "$CMP/riscv-tests/isa/rv64ui/add.S" > "$OUT/rv64ui-add-neg.S"
mkdir -p "$OUT/neg/rv64ui" "$OUT/neg/rv32ui"
cp "$OUT/rv64ui-add-neg.S" "$OUT/neg/rv64ui/add.S"
cp "$CMP/riscv-tests/isa/rv32ui/add.S" "$OUT/neg/rv32ui/add.S"
if ! cmp -s "$OUT/rv64ui-add-neg.S" "$CMP/riscv-tests/isa/rv64ui/add.S" &&
   build_one neg add "$OUT/neg/rv32ui/add.S"; then
  ./sim/tb_chakra_isa "+HEX=$OUT/neg-add.hex" > "$OUT/neg-add.sim.log" 2>&1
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
