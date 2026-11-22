#!/usr/bin/env bash
# run_dhrystone.sh — build Dhrystone and run it on Chakra simulation.
# Usage: ./run_dhrystone.sh [NUMBER_OF_RUNS]
set -euo pipefail
cd "$(dirname "$0")"

RUNS="${1:-1000}"

echo "Building Dhrystone for simulation (${RUNS} runs)..."
./src/build_dhrystone.sh "${RUNS}"

echo "Running Dhrystone on Chakra simulation..."
LOG=src/dhrystone_sim.log
../sim/tb_chakra +IMEM=src/dhrystone.hex +MAXCYC=50000000 | tee "$LOG"
if grep -aqE '\[TB\] (FAIL|TIMEOUT)' "$LOG" || ! grep -aqE '^\[TB\] PASS$' "$LOG"; then
  echo "Dhrystone: FAIL"; exit 1
fi
echo "Dhrystone: PASS"
