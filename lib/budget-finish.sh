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
. "$dir/cc-binary.sh"
binary="$(bf_cc_binary)" || { bf_cc_missing "budget finish"; exit 2; }
exec "$binary" finish-budget-step "$city" "$rig" "$run" "$bead" "$track"
