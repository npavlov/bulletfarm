#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/control-api.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
usage() { cat "$dir/help.md" >&2; exit 2; }
case "${1:-show}" in
  show)
    [ "$#" -le 2 ] || usage
    run="$(jq -rn --arg run "${2:-}" '$run|@uri')"
    result="$(bf_api_request GET "/api/v1/budgets?run=$run")" ;;
  set)
    { [ "$#" -eq 3 ] || [ "$#" -eq 4 ]; } || usage
    [[ "$3" =~ ^(0|[1-9][0-9]{0,15})$ ]] || usage
    [ "${#3}" -lt 16 ] || [[ "$3" < 9007199254740992 ]] || usage
    case "$2" in run) ;; day|witness) [ "$#" -eq 3 ] || usage ;; *) usage ;; esac
    body="$(jq -n --arg scope "$2" --argjson limit "$3" --arg run "${4:-}" '{scope:$scope,limit:$limit,run:$run}')"
    result="$(bf_api_request PUT /api/v1/budgets "$body")" ;;
  inherit)
    [ "$#" -eq 2 ] || usage
    body="$(jq -n --arg run "$2" '{scope:"run",run:$run,inherit:true}')"
    result="$(bf_api_request PUT /api/v1/budgets "$body")" ;;
  *) usage ;;
esac
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
printf '%s\n' "$result" | jq -r '(["BUDGET","RUN","USED","LIMIT","STATUS"],
  (.[]|[.scope,.run,.used,(if .limit==0 then "Unlimited" else .limit end),.status])) | @tsv'
