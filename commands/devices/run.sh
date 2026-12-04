#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/control-api.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
case "${1:-list}" in
  list)
    if [ "$#" -gt 1 ]; then cat "$dir/help.md" >&2; exit 2; fi
    result="$(bf_api_request GET /api/v1/devices)"
    if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
    printf '%s\n' "$result" | jq -r 'if (.devices | length) == 0 then "No paired devices."
      else (["ID","NAME","PAIRED","LAST SEEN"], (.devices[] | [.id,.name,.pairedAt,(.lastSeen // "")])) | @tsv end'
    ;;
  revoke)
    if [ "$#" != 2 ] || ! [[ "$2" =~ ^[a-zA-Z0-9_-]+$ ]]; then cat "$dir/help.md" >&2; exit 2; fi
    result="$(bf_api_request DELETE "/api/v1/devices/$2")"
    if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else printf 'Revoked %s\n' "$2"; fi
    ;;
  *) cat "$dir/help.md" >&2; exit 2 ;;
esac
