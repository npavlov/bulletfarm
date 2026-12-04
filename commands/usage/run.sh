#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/control-api.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
group=day
run=
while [ "$#" -gt 0 ]; do
  if [ "$#" -lt 2 ]; then cat "$dir/help.md" >&2; exit 2; fi
  case "$1" in
    --group) group="$2" ;;
    --run) run="$2" ;;
    *) cat "$dir/help.md" >&2; exit 2 ;;
  esac
  shift 2
done
case "$group" in day|track|role|model|run) ;; unit) [ -n "$run" ] || { cat "$dir/help.md" >&2; exit 2; } ;; *) cat "$dir/help.md" >&2; exit 2 ;; esac
query="group=$group"
if [ -n "$run" ]; then query="$query&run=$(jq -rn --arg run "$run" '$run|@uri')"; fi
result="$(bf_api_request GET "/api/v1/usage?$query")"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
printf '%s\n' "$result" | jq -r 'if length==0 then "No recorded usage." else
  (["ID","GROUP","TRACK","INPUT","OUTPUT","CACHE READ","CACHE WRITE","TOTAL","USD"],
   (.[] | [.key,.label,.track,.input,.output,.cacheRead,.cacheWrite,.tokens,
   (if .costMicrousd==null then "Unpriced" else (.costMicrousd / 1000000) end)])) | @tsv end'
