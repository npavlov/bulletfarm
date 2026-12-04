#!/usr/bin/env bash
# Complete the current assignment, leaving its native gate pending when a token limit applies.
set -eu
[ "$#" -eq 5 ] || { echo 'expected CITY RIG RUN BEAD pipeline|witness' >&2; exit 2; }
city="$1"; rig="$2"; run="$3"; bead="$4"; track="$5"
case "$track" in pipeline|witness) ;; *) exit 2 ;; esac
if [ ! -d "$city/.gc/bulletfarm/budgets" ]; then
  exec "${GC_BIN:-gc}" --city "$city" --rig "$rig" bd close "$bead"
fi
dir="$(cd "$(dirname "$0")" && pwd -P)"
binary="${BULLETFARM_CC_BIN:-bulletfarm-cc}"
if [ -z "${BULLETFARM_CC_BIN:-}" ] && ! command -v "$binary" >/dev/null; then
  binary="$dir/../control-center/bin/bulletfarm-cc"
fi
exec "$binary" finish-budget-step "$city" "$rig" "$run" "$bead" "$track"
