#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/receipt.sh"
[ "$#" = 7 ] || exit 75
action="$1"; city="$2"; name="$3"; rig="$4"; base="$5"; run="$6"; generation="$7"
[[ "$run" =~ ^[a-z0-9][a-z0-9-]*$ && "$generation" =~ ^[1-9][0-9]*$ ]] || exit 75
if [ "$action" = install ]; then
  gates="$city/.gc/bulletfarm/design-gates"
  mkdir -p "$gates" || exit 75
  tmp="$(mktemp "$gates/.design.XXXXXX")" || exit 75
  trap 'rm -f "$tmp"' EXIT
  { printf '#!/bin/bash\n'; bf_gate_env; printf 'exec /bin/bash %q check %q %q %q %q %q %q\n' "$(bf_installed_path "$dir/design-gate.sh")" "$city" "$name" "$rig" "$base" "$run" "$generation"; } > "$tmp" &&
    chmod 700 "$tmp" && mv -f "$tmp" "$gates/$run-$generation.sh" || exit 75
  printf '%s\n' "$gates/$run-$generation.sh"
  exit 0
fi
if [ "$action" = check ]; then
  exec ruby --disable-gems "$dir/gate-output.rb" "$city" "$name" architect "$run" \
    /bin/bash "$dir/design-gate.sh" verify "$city" "$name" "$rig" "$base" "$run" "$generation"
fi
[ "$action" = verify ] && [[ "${GC_BEAD_ID:-}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || exit 75
row="$("${GC_BIN:-gc}" --city "$city" --rig "$name" bd show "$GC_BEAD_ID" --json)" || exit 75
attempt="$(jq -er --arg id "$GC_BEAD_ID" 'if type=="array" then .[0] else . end | select(.id==$id) |
  (.metadata["gc.attempt"] // 1) | tostring | select(test("^[1-9][0-9]*$"))' <<< "$row")" || exit 75
receipt="$city/.gc/bulletfarm/receipts/$run/$GC_BEAD_ID.json"
bf_receipt_check architect "$receipt" "$run" "$GC_BEAD_ID" "$attempt" || { rc=$?; [ "$rc" != 3 ] || rc=1; exit "$rc"; }
exec ruby --disable-gems "$dir/design-flow.rb" verify "$city" "$name" "$rig" "$base" "$run" "$generation" "$receipt"
