#!/usr/bin/env bash
# ==============================================================================
# tests/run_coverage.sh — Aggregated RTL Line Coverage for SS2W (Verilator)
# ==============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

COVDIR="sim/cov"
mkdir -p "$COVDIR/dats"
rm -f "$COVDIR"/dats/*.dat

G="shared/three_sipp_esr/rtl"
R="rtl"

CELLS=(
  "$G/three_sipp_esr_pkg.sv"
  "$G/three_sipp_esr_alu.sv"
  "$G/three_sipp_esr_muldiv.sv"
  "$G/three_sipp_esr_csr.sv"
  "$G/three_sipp_esr_immgen.sv"
  "$G/three_sipp_esr_branch.sv"
  "$G/three_sipp_esr_rvc.sv"
  "$R/ss2w_regfile.sv"
  "$R/ss2w_core.sv"
  "$R/ss2w_soc.sv"
)

VFLAGS="-Wno-fatal -Wno-lint -Wno-UNOPTFLAT -Wno-TIMESCALEMOD -Wno-BLKLOOPINIT -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN --binary --coverage-line -I$G -I$R -Itb -j 0"

echo "[COV-BUILD] Compiling coverage simulators..."
verilator $VFLAGS "${CELLS[@]}" tb/tb_ss2w.sv \
  --top-module tb_ss2w -Mdir "$COVDIR/obj_soc" -o "../tb_soc" > /dev/null

verilator $VFLAGS "${CELLS[@]}" tb/ss2w_isa_soc.sv tb/tb_ss2w_isa.sv \
  --top-module tb_ss2w_isa -Mdir "$COVDIR/obj_isa" -o "../tb_isa" > /dev/null

verilator $VFLAGS "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" tb/tb_three_sipp_esr_alu.sv \
  --top-module tb_three_sipp_esr_alu -Mdir "$COVDIR/obj_alu" -o "../tb_alu" > /dev/null

verilator $VFLAGS "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_rvc.sv" tb/tb_three_sipp_esr_rvc.sv \
  --top-module tb_three_sipp_esr_rvc -Mdir "$COVDIR/obj_rvc" -o "../tb_rvc" > /dev/null

# Compile software
TCP=$(command -v riscv-none-elf-gcc || command -v riscv32-unknown-elf-gcc || command -v riscv64-unknown-elf-gcc)
TCP_DIR=$(dirname "$TCP")
PREFIX=$(basename "$TCP" | sed 's/-gcc$//')
GCC="$TCP_DIR/$PREFIX-gcc"
OBJCOPY="$TCP_DIR/$PREFIX-objcopy"
PYTHON="$(command -v python3 || command -v python)"

mkdir -p programs/build

echo "[COV-BUILD] Compiling test software..."
"$PYTHON" programs/build_smoke.py
"$PYTHON" programs/build_bpbench.py

# Build ss2w_cov.hex
"$GCC" -march=rv32imac_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,-Ttext,0x00000000 -Wl,--no-relax \
  programs/ss2w_cov.S -o programs/build/ss2w_cov.elf
"$OBJCOPY" -O binary -j .text programs/build/ss2w_cov.elf programs/build/ss2w_cov.bin
"$PYTHON" -c '
with open("programs/build/ss2w_cov.bin", "rb") as f:
    b = f.read()
pad = (4 - len(b) % 4) % 4
b += b"\x00" * pad
with open("programs/build/ss2w_cov.hex", "w") as out:
    for i in range(0, len(b), 4):
        w = int.from_bytes(b[i:i+4], byteorder="little")
        out.write(f"{w:08x}\n")
'

echo "[COV-RUN] Running unit testbenches..."
./"$COVDIR"/tb_alu +verilator+coverage+file+"$COVDIR"/dats/alu.dat > /dev/null
./"$COVDIR"/tb_rvc +verilator+coverage+file+"$COVDIR"/dats/rvc_unit.dat > /dev/null

echo "[COV-RUN] Running SoC programs..."
./"$COVDIR"/tb_soc "+IMEM=$(pwd)/programs/build/smoke.hex" +verilator+coverage+file+"$COVDIR"/dats/smoke.dat > /dev/null 2>&1 || true
./"$COVDIR"/tb_soc "+IMEM=$(pwd)/programs/build/bpbench.hex" +verilator+coverage+file+"$COVDIR"/dats/bpbench.dat > /dev/null 2>&1 || true
./"$COVDIR"/tb_soc "+IMEM=$(pwd)/programs/build/ss2w_cov.hex" +verilator+coverage+file+"$COVDIR"/dats/cov.dat > /dev/null 2>&1 || true

echo "[COV-RUN] Running Berkeley ISA test suites..."
for hex in build/isa/*.hex; do
  [ -f "$hex" ] || continue
  tname=$(basename "$hex" .hex)
  ./"$COVDIR"/tb_isa +HEX="$hex" +verilator+coverage+file+"$COVDIR/dats/isa_${tname}.dat" > /dev/null 2>&1 || true
done

echo "[COV-REPORT] Generating annotated coverage report..."
rm -rf "$COVDIR/ann_all"
mkdir -p "$COVDIR/ann_all"
verilator_coverage --annotate "$COVDIR/ann_all" --annotate-min 1 --annotate-all "$COVDIR"/dats/*.dat > /dev/null

python3 - << 'PY'
import os, glob, re

files = glob.glob("sim/cov/ann_all/*")
mod_stats = {}
core_hit = 0
core_total = 0

cov_re = re.compile(r"^(\s*\d+|%[0-9a-fA-F]+)\s")

for f in sorted(files):
    bn = os.path.basename(f)
    if not (bn.endswith(".sv") or bn.endswith(".v")): continue
    if bn.startswith("tb_") or "assert" in bn or "ram" in bn: continue
    hit = 0
    total = 0
    with open(f, "r", errors="ignore") as fp:
        for line in fp:
            if "verilator_coverage:" in line: continue
            m = cov_re.match(line)
            if m:
                token = m.group(1).strip()
                total += 1
                if not token.startswith("%"):
                    hit += 1
    if total > 0:
        mod_stats[bn] = (hit, total, (hit/total)*100)
        core_hit += hit
        core_total += total

print(f"\n=================================================================")
print(f"       SS2W AGGREGATE RTL LINE COVERAGE: {core_hit/core_total*100:.2f}% ({core_hit}/{core_total})")
print(f"=================================================================\n")
for m, (h, t, p) in sorted(mod_stats.items(), key=lambda x: x[1][2], reverse=True):
    print(f"{m:32s}: {h:4d} / {t:4d} ({p:6.2f}%)")
print("-" * 55)
PY
