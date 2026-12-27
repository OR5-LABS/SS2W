#!/usr/bin/env bash
# run_directed.sh — directed tests (sw/directed/*.S), one program per bug found by the
# architecture tests, random co-simulation or review. Each stores 1 to tohost on success.
set -euo pipefail
cd "$(dirname "$0")"
PFX=""
for p in "${RISCV_TC:+$RISCV_TC/}riscv-none-elf-" riscv-none-elf- riscv64-unknown-elf- riscv32-unknown-elf-; do
  if command -v "${p}gcc" > /dev/null 2>&1; then PFX=$p; break; fi
done
[ -n "$PFX" ] || { echo "no RISC-V GCC found (set RISCV_TC)"; exit 1; }
G=shared/three_sipp_esr/rtl; mkdir -p sim programs/build
V="${VERILATOR:-verilator --binary --timing -j ${JOBS:-2} -Wno-fatal -Wno-BLKLOOPINIT -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN}"
CORE="$G/three_sipp_esr_pkg.sv $G/three_sipp_esr_alu.sv $G/three_sipp_esr_muldiv.sv $G/three_sipp_esr_csr.sv
  $G/three_sipp_esr_immgen.sv $G/three_sipp_esr_branch.sv $G/three_sipp_esr_rvc.sv rtl/ss2w_regfile.sv rtl/ss2w_core.sv"
$V -I$G -Irtl --top-module tb_ss2w --Mdir sim/v_directed -o ../tb_directed $CORE rtl/ss2w_soc.sv tb/tb_ss2w.sv > sim/build_directed.log 2>&1 \
  || { tail -20 sim/build_directed.log; echo "directed: build FAILED"; exit 1; }
$V -DRISCV_DEBUG -I$G -Irtl --top-module tb_ss2w_halt --Mdir sim/v_halt -o ../tb_halt $CORE tb/tb_ss2w_halt.sv > sim/build_halt.log 2>&1 \
  || { tail -20 sim/build_halt.log; echo "halt: build FAILED"; exit 1; }
bad=0
for f in sw/directed/*.S; do
  t=$(basename "$f" .S); b=programs/build/dir_$t
  "${PFX}gcc" -march=rv32imac_zicsr -mabi=ilp32 -nostdlib -nostartfiles -static -fno-pic -Wl,--no-relax -Isw/directed -T sw/directed/link.ld "$f" -o $b.elf
  "${PFX}objcopy" -O binary -j .text $b.elf $b.bin
  python3 sw/bin2hex.py $b.bin $b.hex > /dev/null
  if [ $t = halt_stress ]; then   # halts and resumes at random moments, debug build
    ./sim/tb_halt +IMEM="$PWD/$b.hex" > sim/dir_$t.log 2>&1 || true; ok='^HALT: PASS'
  else
    ./sim/tb_directed +IMEM="$PWD/$b.hex" +MAXCYC=100000 > sim/dir_$t.log 2>&1 || true; ok='^\[TB\] PASS$'
  fi
  if grep -q "$ok" sim/dir_$t.log; then echo "directed $t: PASS"; else echo "directed $t: FAIL"; bad=1; fi
done
exit $bad
