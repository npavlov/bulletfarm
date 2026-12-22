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
elif [ "$#" -eq 1 ] && [ "$1" = published ]; then
  result="$(bf_api_request GET /api/v1/prices/published)"
  if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
  printf '%s\n' "$result" | jq -r '
    (if (.models | length)==0 then "No published prices for the models this city configures or has used." else
      ((["MODEL","INPUT","OUTPUT","CACHE READ","CACHE WRITE","CACHE WRITE 1H","IN THIS CITY"],
        (.models[] | [.price.model,.price.input,.price.output,.price.cacheRead,.price.cacheWrite,(.price.cacheWrite1h // ""),
          ({missing:"no price",different:"other rates",saved:"confirmed"}[.priceState] // .priceState)])) | @tsv),
      ([.models[].price | "Source: \(.source), read \(.asOf)"] | unique[]) end),
    (.withoutPrice[] | "No price: \(.model). \(.reason)"),
    (if any(.models[]; .priceState != "saved") then "Save them: bulletfarm prices confirm" +
      ([.models[] | select(.priceState != "saved") | " " + .price.model] | join("")) else empty end)'
  exit 0
elif [ "$#" -ge 2 ] && [ "$1" = confirm ]; then
  shift
  body="$(jq -n '{models: $ARGS.positional}' --args -- "$@")"
  result="$(bf_api_request POST /api/v1/prices/published "$body")"
elif { [ "$#" -eq 6 ] || [ "$#" -eq 7 ]; } && [ "$1" = set ]; then
  body="$(jq -n --arg model "$2" --arg input "$3" --arg output "$4" --arg read "$5" --arg write "$6" --arg hour "${7:-}" \
    '{model:$model,input:$input,output:$output,cacheRead:$read,cacheWrite:$write} + (if $hour=="" then {} else {cacheWrite1h:$hour} end)')"
  result="$(bf_api_request PUT /api/v1/prices "$body")"
else
  cat "$dir/help.md" >&2
  exit 2
fi
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
printf '%s\n' "$result" | jq -r 'if type=="array" then . else [.] end |
  if length==0 then "No model prices configured. See the published ones with: bulletfarm prices published" else
  (["MODEL","INPUT","OUTPUT","CACHE READ","CACHE WRITE","CACHE WRITE 1H","SOURCE","READ ON"],
   (.[] | [.model,.input,.output,.cacheRead,.cacheWrite,(.cacheWrite1h // ""),(if (.source // "")=="" then "entered by hand" else .source end),(.asOf // "")])) | @tsv end'
