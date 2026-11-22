#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
RUNS="${1:-10}"
echo "Building CoreMark for simulation ($RUNS iterations)..."
./src/build_coremark.sh "$RUNS"
echo "Running CoreMark on Chakra simulation..."
LOG=src/coremark_sim.log
../sim/tb_chakra +IMEM=src/coremark.hex +MAXCYC=50000000 | tee "$LOG"
if grep -aqE '\[TB\] (FAIL|TIMEOUT)|Errors detected' "$LOG" \
   || ! grep -aqE '^\[TB\] PASS$' "$LOG" \
   || ! grep -aq 'Correct operation validated' "$LOG"; then
  echo "CoreMark: FAIL"; exit 1
fi
echo "CoreMark: PASS"
