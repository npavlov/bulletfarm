#!/usr/bin/env bash
# Snapshot human discussions for the final review. --current prints a fresh
# view for comparison without replacing the evidence already examined.
set -eu
set -o pipefail
[ "$#" -eq 4 ] || { [ "$#" -eq 5 ] && [ "$5" = --current ]; } || exit 2
dir="$(cd "$(dirname "$0")/../.." && pwd -P)"
city="$(cd "$1" && pwd -P)"; rig="$2"; intake="$3"; workspace="$(cd "$4" && pwd -P)"
[[ "$rig" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ && "$intake" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || exit 2
[ "$workspace" = "$city/.gc/bulletfarm/reviews/$rig/$intake" ] || exit 2
meta="$("${GC_BIN:-gc}" --city "$city" --rig "$rig" bd show "$intake" --json | jq -ce --arg id "$intake" 'if type=="array" then .[0] else . end | select(.id==$id) | .metadata')"
field() { jq -er --arg key "bf.$1" '.[$key] | select(. != null) | tostring' <<< "$meta"; }
read_threads() {
  /bin/bash "$dir/lib/forge.sh" --forge "$(field forge)" --repo "$(field repository)" --host "$(field host)" discussions "$(field change_number)"
}
if [ "${5:-}" = --current ]; then read_threads; exit; fi
tmp="$(mktemp "$workspace/.discussions.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
read_threads > "$tmp"
chmod 400 "$tmp"
mv -f "$tmp" "$workspace/discussions.json"
