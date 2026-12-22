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
  { printf '#!/bin/bash\n'; bf_gate_env "$city"; printf 'exec /bin/bash %q check %q %q %q %q %q %q\n' "$(bf_installed_path "$dir/review-gate.sh")" "$city" "$name" "$rig" "$base" "$run" "$assignment"; } > "$tmp" &&
    chmod 700 "$tmp" && mv -f "$tmp" "$gates/$assignment.sh" || exit 75
  printf '%s\n' "$gates/$assignment.sh"
  exit 0
fi
if [ "$action" = check ]; then
  exec ruby --disable-gems "$dir/gate-output.rb" "$city" "$name" design-reviewer "$run" \
    /bin/bash "$dir/review-gate.sh" verify "$city" "$name" "$rig" "$base" "$run" "$assignment"
fi
[ "$action" = verify ] && [[ "${GC_BEAD_ID:-}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || exit 75
row="$(bf_gate_store "$city" "$name" show "$GC_BEAD_ID" --json)" || exit 75
attempt="$(jq -er --arg id "$GC_BEAD_ID" 'if type=="array" then .[0] else . end | select(.id==$id) |
  (.metadata["gc.attempt"] // 1) | tostring | select(test("^[1-9][0-9]*$"))' <<< "$row")" || exit 75
receipt="$city/.gc/bulletfarm/receipts/$run/$GC_BEAD_ID.json"
bf_receipt_check design-reviewer "$receipt" "$run" "$GC_BEAD_ID" "$attempt" || { rc=$?; [ "$rc" != 3 ] || rc=1; exit "$rc"; }
ruby --disable-gems "$dir/design-flow.rb" verify-review "$city" "$name" "$rig" "$base" "$run" "$assignment" "$receipt"
rc="$?"
if [ "$rc" = 4 ]; then
  # The review step is halted and the Architect has the next revision. When gc
  # cut this gate off meanwhile, end the attempt it may have started.
  ruby --disable-gems "$dir/gate-halt.rb" settle "$city" "$name" "$GC_BEAD_ID" \
    "Design revision requested: $(jq -r '.summary' "$receipt")" || exit 75
  exit 1
fi
exit "$rc"
