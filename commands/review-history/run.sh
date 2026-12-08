#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/control-api.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
limit=50
offset=0
order=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --order)
      if [ "$#" -lt 2 ] || ! [[ "$2" =~ ^review-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$ ]]; then cat "$dir/help.md" >&2; exit 2; fi
      order="$2"
      shift 2 ;;
    --limit|--offset)
      if [ "$#" -lt 2 ] || ! [[ "$2" =~ ^[0-9]+$ ]]; then cat "$dir/help.md" >&2; exit 2; fi
      if [ "$1" = --limit ]; then
        if [ "${#2}" -gt 3 ] || [ "$2" -lt 1 ] || [ "$2" -gt 100 ]; then cat "$dir/help.md" >&2; exit 2; fi
        limit="$2"
      else
        offset="$2"
      fi
      shift 2 ;;
    *) cat "$dir/help.md" >&2; exit 2 ;;
  esac
done
query="limit=$limit&offset=$offset"
if [ -n "$order" ]; then query="$query&order=$order"; fi
result="$(bf_api_request GET "/api/v1/review-history?$query")"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
printf '%s\n' "$result" | jq -r 'if (.reviews | length) == 0 then "No completed reviews."
  else (["CHANGE","VERDICT","LANES","FINDINGS","POSTED","TOKENS","COST (USD)","LINK"],
    (.reviews[] | [(.repository + (if .forge == "gitlab" then " !" else " #" end) + (.changeNumber | tostring)),
      .verdict, (.lanes | join(",")), .findingsCount, .posted, (.tokens // "unrecorded"),
      (if .costMicrousd == null then "unpriced" else (.costMicrousd / 1000000) end), (.url // "")])) | @tsv end'
