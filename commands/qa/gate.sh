#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/receipt.sh"
[ "$#" = 7 ] || exit 75
verb="$1"; city="$2"; rig="$3"; root="$4"; base="$5"; qa="$6"; source_id="$7"
if [ "$verb" = install ]; then
  path="$city/.gc/bulletfarm/qa-gates/$rig"
  mkdir -p "$path"
  tmp="$(mktemp "$path/.gate.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT
  { printf '#!/bin/bash\n'; bf_gate_env "$city"; printf 'exec /bin/bash %q check %q %q %q %q %q %q\n' "$(bf_installed_path "$dir/gate.sh")" "$city" "$rig" "$root" "$base" "$qa" "$source_id"; } > "$tmp"
  chmod 700 "$tmp" && mv -f "$tmp" "$path/$qa.sh"
  printf '%s\n' "$path/$qa.sh"
  exit 0
fi
[ "$verb" = check ] || exit 75
exec ruby --disable-gems "$dir/qa.rb" gate "$city" "$rig" "$root" "$base" "$source_id" 1 "$qa"
