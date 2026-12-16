#!/usr/bin/env bash
# Trusted post-step check for roles working on the run branch. The publisher
# is no agent: it is the parked step `bulletfarm resume` and `bulletfarm
# update` close to publish a revision recorded as bf.verified_head. The
# resolver is the agent finishing an update's merge; its work is the commit.
# Neither has a receipt to check.
set -u
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/receipt.sh"
[ "$#" = 7 ] || exit 75
action="$1"; city="$2"; name="$3"; rig="$4"; base="$5"; run="$6"; role="$7"
[[ "$run" =~ ^[a-z0-9][a-z0-9-]*$ ]] || exit 75
case "$role" in integrator|solo|tester|publisher|resolver) ;; *) exit 75 ;; esac
if [ "$action" = install ]; then
  root="$city/.gc/bulletfarm/run-gates"
  mkdir -p "$root" || exit 75
  tmp="$(mktemp "$root/.gate.XXXXXX")" || exit 75
  trap 'rm -f "$tmp"' EXIT
  { printf '#!/bin/bash\n'; bf_gate_env; printf 'exec /bin/bash %q check %q %q %q %q %q %q\n' "$(bf_installed_path "$dir/final-gate.sh")" "$city" "$name" "$rig" "$base" "$run" "$role"; } > "$tmp" &&
    chmod 700 "$tmp" && mv -f "$tmp" "$root/$run-$role.sh" || exit 75
  printf '%s\n' "$root/$run-$role.sh"
  exit 0
fi
if [ "$action" = check ]; then
  exec ruby --disable-gems "$dir/gate-output.rb" "$city" "$name" "$role" "$run" \
    /bin/bash "$dir/final-gate.sh" verify "$city" "$name" "$rig" "$base" "$run" "$role"
fi
[ "$action" = verify ] && [[ "${GC_BEAD_ID:-}" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] || exit 75
row="$("${GC_BIN:-gc}" --city "$city" --rig "$name" bd show "$GC_BEAD_ID" --json)" || exit 75
attempt="$(jq -er --arg id "$GC_BEAD_ID" --arg run "$run" --arg role "$role" '
  if type=="array" then .[0] else . end | select(.id==$id and .metadata["bf.run_id"]==$run and .metadata["bf.role"]==$role) |
  (.metadata["gc.attempt"] // 1) | tostring | select(test("^[1-9][0-9]*$"))' <<< "$row")" || exit 75
case "$role" in publisher|resolver)
  exec ruby --disable-gems "$dir/pipeline-final.rb" "$city" "$name" "$rig" "$base" "$run" "$role" - ;;
esac
receipt="$city/.gc/bulletfarm/receipts/$run/$GC_BEAD_ID.json"
bf_receipt_check "$role" "$receipt" "$run" "$GC_BEAD_ID" "$attempt" || { rc=$?; [ "$rc" != 3 ] || rc=1; exit "$rc"; }
exec ruby --disable-gems "$dir/pipeline-final.rb" "$city" "$name" "$rig" "$base" "$run" "$role" "$receipt"
