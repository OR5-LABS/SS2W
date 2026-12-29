#!/usr/bin/env bash
# run.sh <spike source> <spike build> <work dir> <first seed> <seeds> <instructions per seed>
# SS2W against Spike (linked as a library) with random programs: without and with memory wait states.
# One seed in four runs without interrupts.
set -uo pipefail
S=$(realpath "$1") B=$(realpath "$2") W=$(mkdir -p "$3" && realpath "$3") a=$4 n=$5 N=$6; H=$(cd "$(dirname "$0")" && pwd); R=$(realpath "$H/../.."); export OBJCACHE=
for w in 0 1; do bash "$H/build.sh" "$S" "$B" "$W/wait$w" "$R" "-GSTALL=$w" && { echo "== wait$w"; "$W/wait$w/sim" $a $n $N; }; done
