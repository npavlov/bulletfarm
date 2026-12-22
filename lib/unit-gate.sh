#!/usr/bin/env bash
# Install one trusted gc exec check per rig, or run that check for a Hand.
set -u
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/worktree.sh"
. "$dir/receipt.sh"
[ "$#" -eq 5 ] || { bf_err 'usage: unit-gate.sh install|check CITY RIG_NAME RIG WORKTREE_BASE'; exit 75; }
mode="$1"; city="$2"; name="$3"; rig="$4"; base="$5"
[[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || exit 75
role=implementer
case "$mode" in *-tester) role=tester ;; esac
if [ "$mode" = install ] || [ "$mode" = install-tester ]; then
  root="$city/.gc/bulletfarm/unit-gates"
  mkdir -p "$root" || exit 75
  tmp="$(mktemp "$root/.gate.XXXXXX")" || exit 75
  trap 'rm -f "$tmp"' EXIT
  check=check; gate="$root/$name.sh"
  if [ "$role" = tester ]; then check=check-tester; gate="$root/$name-tester.sh"; fi
  { printf '#!/bin/bash\n'; bf_gate_env "$city"; printf 'exec /bin/bash %q %q %q %q %q %q\n' "$(bf_installed_path "$dir/unit-gate.sh")" "$check" "$city" "$name" "$rig" "$base"; } > "$tmp" &&
    chmod 700 "$tmp" && mv -f "$tmp" "$gate" || exit 75
  printf '%s\n' "$gate"
  exit 0
fi
if [ "$mode" = check ] || [ "$mode" = check-tester ]; then
  exec ruby --disable-gems "$dir/gate-output.rb" "$city" "$name" "$role" --unit \
    /bin/bash "$dir/unit-gate.sh" "verify-${role}" "$city" "$name" "$rig" "$base"
fi
{ [ "$mode" = verify-implementer ] || [ "$mode" = verify-tester ]; } && [ -n "${GC_BEAD_ID:-}" ] || { bf_err 'unit gate needs its gc iteration'; exit 75; }
beads() { bf_gate_store "$city" "$name" "$@"; }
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
[[ "$GC_BEAD_ID" =~ ^[[:alnum:]][[:alnum:]_.-]*$ ]] || { bf_err 'invalid iteration id'; exit 75; }
attempt="$(jq -er '(.["gc.attempt"] // "1") | tostring | select(test("^[1-9][0-9]*$"))' <<< "$iteration")" || exit 75
unit_exit() {
  local rc=$? logical cap reason
  trap - EXIT
  # An outage the gate could not wait out uses the attempt like a refusal. An
  # operator's retry of the gate is no attempt of its own.
  if { [ "$rc" = 1 ] || { [ "$rc" = 75 ] && [ -n "${BF_GATE_STARTED:-}" ]; }; } && jq -e 'has("bf.unit_needs")' <<< "$assignment" >/dev/null; then
    logical="$(field gc.logical_bead_id <<< "$iteration")" || exit 75
    cap="$(metadata "$logical" | field gc.max_attempts)" || exit 75
    if [ "$attempt" -ge "$cap" ]; then
      # A gate that halted its step for a person says why (lib/gate-halt.rb).
      reason="$(metadata "$GC_BEAD_ID" | jq -r 'select(.["bf.gate_halted"]=="true") | .["gc.failure_reason"] // empty')"
      ruby --disable-gems "$dir/unit-failure.rb" "$city" "$name" "$run" "$member" \
        "${reason:-The $role gate did not pass attempt $attempt of $cap}" || exit 75
    fi
  fi
  exit "$rc"
}
trap unit_exit EXIT
specialist="$(jq -r '.["bf.implementation_role"] // empty' <<< "$assignment")" || exit 75
if [ -n "$specialist" ]; then
  case "$specialist" in backend|frontend|fullstack|security) ;; *) bf_err 'unknown unit specialist'; exit 1 ;; esac
  expected="$specialist"
  if [ "$role" = tester ]; then
    [ "$(jq -r '.["bf.tester"] | tostring' <<< "$assignment")" = true ] || { bf_err 'unit has no Tester assignment'; exit 1; }
    expected=tester
  fi
  [ "$(field gc.routed_to <<< "$iteration")" = "$name/bulletfarm.$expected" ] || { bf_err 'attempt does not match assigned specialist pool'; exit 1; }
fi
receipt="$city/.gc/bulletfarm/receipts/$run/$GC_BEAD_ID.json"
bf_receipt_check "$role" "$receipt" "$run" "$GC_BEAD_ID" "$attempt" || {
  rc=$?; [ "$rc" = 3 ] && rc=1; exit "$rc";
}
branch="bulletfarm/unit-$run/$unit"
jq -e --arg unit "$unit" --arg role "$role" --arg tree "$tree" --arg branch "$branch" \
  '(.role==$role) and ($role=="tester" or .unit_id==$unit) and .worktree==$tree and .branch==$branch' "$receipt" >/dev/null ||
  { bf_err 'receipt must name the assigned role, unit checkout and branch'; exit 1; }
# What the receipt says verified each criterion must be a command that passed.
ruby --disable-gems "$dir/verification.rb" check "$city" "$name" "$tree" "$receipt" || exit "$?"
tip="$(git -C "$tree" rev-parse HEAD)" || exit 75
if [ "$role" = tester ]; then
  hand="$(field bf.hand_head <<< "$assignment")" || exit 75
  git -C "$tree" merge-base --is-ancestor "$hand" "$tip" || { bf_err 'tester checkout does not contain the passed Hand revision'; exit 1; }
  expected="$(field bf.unit_acceptance <<< "$assignment")" || exit 75
  jq -e --arg tip "$tip" --argjson wanted "$expected" '
    .head_sha==$tip and (([.acceptance[].criterion, .manual_qa[]?.criterion]) as $covered |
      (($wanted-$covered)|length)==0)' "$receipt" >/dev/null ||
    { bf_err 'tester receipt must cover unit criteria at the actual head'; exit 1; }
fi
ruby --disable-gems "$dir/unit-gate.rb" "$city" "$name" "$tree" "$receipt" <<< "$assignment" || exit "$?"
testing="$(jq -r 'if has("bf.tester") then .["bf.tester"]|tostring else "" end' <<< "$assignment")"
if [ -n "$testing" ]; then
  head_key=bf.hand_head; [ "$role" != tester ] || head_key=bf.tested_head
  beads update "$member" --set-metadata "$head_key=$tip" --set-metadata "bf.${role}_receipt=$receipt" >/dev/null || exit 75
fi
if [ "$role" = implementer ] && [ "$testing" = true ]; then exit 0; fi
latch="$(jq -r '.["bf.success_gate"] // empty' <<< "$assignment")"
if [ -n "$latch" ]; then
  owns="$(metadata "$latch" | field bf.success_for)" && [ "$owns" = "$member" ] || exit 75
  # The units that need this one start from its verified head. They wait for
  # the markers closed below, so none has started yet.
  ruby --disable-gems "$dir/unit-needs.rb" release "$city" "$name" "$rig" "$base" "$run" "$member" || exit 75
fi
beads close "$member" --reason "Unit $unit passed the profile checks" >/dev/null || exit 75
if [ -n "$latch" ]; then
  beads close "$latch" --reason "Verified unit $unit at $tip" >/dev/null || exit 75
fi
