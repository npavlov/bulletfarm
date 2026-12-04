#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/control-api.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "$#" -gt 1 ]; then cat "$dir/help.md" >&2; exit 2; fi
case "${1:-status}" in
  status) result="$(bf_api_request GET /api/v1/network)" ;;
  local|lan) result="$(bf_api_request PUT /api/v1/network "{\"access\":\"$1\"}")" ;;
  *) cat "$dir/help.md" >&2; exit 2 ;;
esac
if [ "$BF_JSON" = 1 ]; then
  printf '%s\n' "$result"
else
  printf '%s\n' "$result" | jq -r '"Current: " + .currentListen, "Next start: " + .nextListen,
    if .startupOverride then "Startup flags or environment control this address."
    elif .currentListen != .nextListen then "Restart the control center to apply the setting."
    else empty end'
  if [ "${1:-status}" = lan ]; then
    printf '%s\n' 'The LAN setting listens on all IPv4 interfaces. Remote requests are refused until device pairing is available.'
  fi
fi
