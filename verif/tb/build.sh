#!/usr/bin/env bash
# build.sh <repo root> <out dir on an executable file system> [extra verilator args]
set -euo pipefail
R=$(realpath "$1"); O=$2; shift 2; H=$(cd "$(dirname "$0")" && pwd); G=$R/shared/three_sipp_esr/rtl; mkdir -p "$O"
verilator --cc --exe --build -j "${J:-1}" -O3 --assert -DRISCV_FORMAL -CFLAGS -O2 --top vtop -Wno-fatal -Wno-lint "$@" \
  -I$G -I$R/rtl --Mdir "$O/obj" -o vtop $G/three_sipp_esr_{pkg,alu,muldiv,csr,immgen,branch,rvc}.sv \
  $R/rtl/ss2w_regfile.sv $R/rtl/ss2w_core.sv $H/vtop.sv $H/vtop.cpp > "$O/build.log" 2>&1 || { grep -m12 rror "$O/build.log"; exit 1; }
