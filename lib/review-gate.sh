#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/receipt.sh"
[ "$#" = 7 ] || exit 75
action="$1"; city="$2"; name="$3"; rig="$4"; base="$5"; run="$6"; assignment="$7"
[[ "$run" =~ ^[a-z0-9][a-z0-9-]*$ && "$assignment" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || exit 75
if [ "$action" = install ]; then
  gates="$city/.gc/bulletfarm/design-review-gates"
  mkdir -p "$gates" || exit 75
  tmp="$(mktemp "$gates/.review.XXXXXX")" || exit 75
  trap 'rm -f "$tmp"' EXIT
  printf '#!/bin/bash\nexec /bin/bash %q check %q %q %q %q %q %q\n' "$dir/review-gate.sh" "$city" "$name" "$rig" "$base" "$run" "$assignment" > "$tmp" &&
    chmod 700 "$tmp" && mv -f "$tmp" "$gates/$assignment.sh" || exit 75
  printf '%s\n' "$gates/$assignment.sh"
  exit 0
fi
if [ "$action" = check ]; then
  exec ruby --disable-gems "$dir/gate-output.rb" "$city" "$name" design-reviewer "$run" \
    /bin/bash "$dir/review-gate.sh" verify "$city" "$name" "$rig" "$base" "$run" "$assignment"
fi
[ "$action" = verify ] && [[ "${GC_BEAD_ID:-}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || exit 75
row="$("${GC_BIN:-gc}" --city "$city" --rig "$name" bd show "$GC_BEAD_ID" --json)" || exit 75
attempt="$(jq -er --arg id "$GC_BEAD_ID" 'if type=="array" then .[0] else . end | select(.id==$id) |
  (.metadata["gc.attempt"] // 1) | tostring | select(test("^[1-9][0-9]*$"))' <<< "$row")" || exit 75
receipt="$city/.gc/bulletfarm/receipts/$run/$GC_BEAD_ID.json"
bf_receipt_check design-reviewer "$receipt" "$run" "$GC_BEAD_ID" "$attempt" || { rc=$?; [ "$rc" != 3 ] || rc=1; exit "$rc"; }
ruby --disable-gems "$dir/design-flow.rb" verify-review "$city" "$name" "$rig" "$base" "$run" "$assignment" "$receipt"
rc="$?"
if [ "$rc" = 4 ]; then
  # A material revision belongs to a new Architect generation, not another
  # review attempt against the rejected bytes. Stop this native review loop:
  # gc honours the hard-failure mark only on a halted attempt, which
  # lib/gate-output.rb turns into one re-read and no further attempt.
  logical="$(jq -er 'if type=="array" then .[0] else . end | .metadata["gc.logical_bead_id"] | strings' <<< "$row")" || exit 75
  reason="$(jq -er '.summary' "$receipt")" || exit 75
  for bead in "$GC_BEAD_ID" "$logical"; do
    halted=()
    [ "$bead" != "$GC_BEAD_ID" ] || halted=(--set-metadata bf.gate_halted=true)
    "${GC_BIN:-gc}" --city "$city" --rig "$name" bd update "$bead" \
      --set-metadata gc.failure_class=hard --set-metadata gc.outcome=fail \
      --set-metadata "gc.failure_reason=Design revision requested: $reason" ${halted[@]+"${halted[@]}"} >/dev/null || exit 75
  done
  exit 1
fi
exit "$rc"
