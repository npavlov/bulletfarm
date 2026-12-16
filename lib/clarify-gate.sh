#!/usr/bin/env bash
# The clarify step's exec gate, shared by the Architect and Solo.
#   install CITY RIG_NAME RIG WORKTREE_BASE RUN ROLE  -> prints the gate path
#   check   ...                                       (run by gc after the step closes)
# A valid receipt writes questions.md; with questions it holds the next step
# with a native human gate until the operator answers.
set -u
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/receipt.sh"
[ "$#" = 7 ] || exit 75
action="$1"; city="$2"; name="$3"; rig="$4"; base="$5"; run="$6"; role="$7"
[[ "$run" =~ ^[a-z0-9][a-z0-9-]*$ ]] || exit 75
case "$role" in architect|solo) ;; *) exit 75 ;; esac
if [ "$action" = install ]; then
  gates="$city/.gc/bulletfarm/clarify-gates"
  mkdir -p "$gates" || exit 75
  tmp="$(mktemp "$gates/.clarify.XXXXXX")" || exit 75
  trap 'rm -f "$tmp"' EXIT
  { printf '#!/bin/bash\n'; bf_gate_env; printf 'exec /bin/bash %q check %q %q %q %q %q %q\n' "$(bf_installed_path "$dir/clarify-gate.sh")" "$city" "$name" "$rig" "$base" "$run" "$role"; } > "$tmp" &&
    chmod 700 "$tmp" && mv -f "$tmp" "$gates/$run-$role.sh" || exit 75
  printf '%s\n' "$gates/$run-$role.sh"
  exit 0
fi
if [ "$action" = check ]; then
  exec ruby --disable-gems "$dir/gate-output.rb" "$city" "$name" "$role" "$run" \
    /bin/bash "$dir/clarify-gate.sh" verify "$city" "$name" "$rig" "$base" "$run" "$role"
fi
[ "$action" = verify ] && [[ "${GC_BEAD_ID:-}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || exit 75
row="$("${GC_BIN:-gc}" --city "$city" --rig "$name" bd show "$GC_BEAD_ID" --json)" || exit 75
attempt="$(jq -er --arg id "$GC_BEAD_ID" --arg run "$run" 'if type=="array" then .[0] else . end |
  select(.id==$id and .metadata["bf.run_id"]==$run and .metadata["bf.action"]=="clarify") |
  (.metadata["gc.attempt"] // 1) | tostring | select(test("^[1-9][0-9]*$"))' <<< "$row")" || exit 75
receipt="$city/.gc/bulletfarm/receipts/$run/$GC_BEAD_ID.json"
bf_receipt_check clarify "$receipt" "$run" "$GC_BEAD_ID" "$attempt" || { rc=$?; [ "$rc" != 3 ] || rc=1; exit "$rc"; }
exec ruby --disable-gems "$dir/design-flow.rb" verify-clarify "$city" "$name" "$rig" "$base" "$run" "$GC_BEAD_ID" "$receipt"
