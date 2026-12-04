#!/usr/bin/env bash
# Install one trusted gc exec check per rig, or run that check for a Hand.
set -u
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/worktree.sh"
[ "$#" -eq 5 ] || { bf_err 'usage: unit-gate.sh install|check CITY RIG_NAME RIG WORKTREE_BASE'; exit 75; }
mode="$1"; city="$2"; name="$3"; rig="$4"; base="$5"
[[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || exit 75
if [ "$mode" = install ]; then
  root="$city/.gc/bulletfarm/unit-gates"
  mkdir -p "$root" || exit 75
  tmp="$(mktemp "$root/.gate.XXXXXX")" || exit 75
  trap 'rm -f "$tmp"' EXIT
  printf '#!/bin/bash\nexec /bin/bash %q check %q %q %q %q\n' "$dir/unit-gate.sh" "$city" "$name" "$rig" "$base" > "$tmp" &&
    chmod 700 "$tmp" && mv -f "$tmp" "$root/$name.sh" || exit 75
  printf '%s\n' "$root/$name.sh"
  exit 0
fi
[ "$mode" = check ] && [ -n "${GC_BEAD_ID:-}" ] || { bf_err 'unit gate needs its gc iteration'; exit 75; }
beads() { "${GC_BIN:-gc}" --city "$city" --rig "$name" bd "$@"; }
metadata() {
  local data
  data="$(beads show "$1" --json)" || return 1
  printf '%s\n' "$data" | jq -ce --arg id "$1" 'if type=="array" then .[0] else . end | select(.id==$id) | .metadata | objects'
}
field() { jq -er --arg k "$1" '.[$k] | strings | select(length>0)'; }
iteration="$(metadata "$GC_BEAD_ID")" || exit 75
root_id="$(field gc.root_bead_id <<< "$iteration")" || exit 75
workflow="$(metadata "$root_id")" || exit 75
member="$(field gc.drain_member_id <<< "$workflow")" || exit 75
assignment="$(metadata "$member")" || exit 75
run="$(field bf.run_id <<< "$assignment")" && unit="$(field bf.unit_id <<< "$assignment")" &&
  _bf_worktree_id "$run" && _bf_worktree_id "$unit" || { bf_err 'unit gate needs a valid run and unit assignment'; exit 75; }
tree="$(_bf_worktree_path "$rig" "$base" "$run/units/$unit")" &&
  _bf_worktree_owned "$rig" "$tree" "bulletfarm/unit-$run/$unit" || { bf_err 'assigned unit checkout unavailable'; exit 75; }
ruby --disable-gems "$dir/unit-gate.rb" "$city" "$name" "$tree" <<< "$assignment" || exit "$?"
beads close "$member" --reason "Unit $unit passed the profile checks" >/dev/null || exit 75
