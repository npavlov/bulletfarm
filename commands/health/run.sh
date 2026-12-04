#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/control-api.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
[ "$#" -eq 0 ] || { cat "$dir/help.md" >&2; exit 2; }
result="$(bf_api_request GET /api/v1/health)"
if [ "$BF_JSON" = 1 ]; then
  printf '%s\n' "$result"
else
  jq -r 'def dependency($name): [$name, (if .ok then "ok" else "degraded" end), .version, .detail] | map(select(. != null and . != "")) | join("  ");
    "Control center  \(.status)  \(.version)", (.gc | dependency("Gas City")), (.store | dependency("SQLite"))' <<< "$result"
fi
jq -e '.status == "ok"' <<< "$result" >/dev/null
