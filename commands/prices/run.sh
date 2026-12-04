#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/control-api.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "$#" -eq 0 ] || { [ "$#" -eq 1 ] && [ "$1" = list ]; }; then
  result="$(bf_api_request GET /api/v1/prices)"
elif [ "$#" -eq 6 ] && [ "$1" = set ]; then
  body="$(jq -n --arg model "$2" --arg input "$3" --arg output "$4" --arg read "$5" --arg write "$6" \
    '{model:$model,input:$input,output:$output,cacheRead:$read,cacheWrite:$write}')"
  result="$(bf_api_request PUT /api/v1/prices "$body")"
else
  cat "$dir/help.md" >&2
  exit 2
fi
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
printf '%s\n' "$result" | jq -r 'if type=="array" then . else [.] end |
  if length==0 then "No model prices configured." else
  (["MODEL","INPUT","OUTPUT","CACHE READ","CACHE WRITE"],(.[] | [.model,.input,.output,.cacheRead,.cacheWrite])) | @tsv end'
