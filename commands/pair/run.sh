#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/control-api.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "$#" != 0 ]; then cat "$dir/help.md" >&2; exit 2; fi
result="$(bf_api_request POST /api/v1/pairings)"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
# Two module rows per terminal line. Explicit colours also work on dark
# terminals. Four empty modules surround the symbol on every side.
printf '%s\n' "$result" | jq -r '
  .modules as $m | ($m | length) as $n |
  def ink($x; $y): ($x >= 0 and $x < $n and $y >= 0 and $y < $n and $m[$y][$x]);
  (range(-4; $n + 4; 2) as $y |
   "\u001b[30;107m" + ([range(-4; $n + 4) as $x |
     if ink($x;$y) and ink($x;$y+1) then "█"
     elif ink($x;$y) then "▀" elif ink($x;$y+1) then "▄" else " " end] | join("")) + "\u001b[0m"),
  .link, ("Expires at " + .expiresAt)'
