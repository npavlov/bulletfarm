# shellcheck shell=bash
# Automation activity, read from the control center: the order files say what
# an automation is; its runs are in the rig's beads, which the service reads.
# Sourced by the order and qa-order verbs after lib/cli.sh and lib/control-api.sh.

# bf_order_list_activity review|qa — every automation of the kind with its last run and its last check.
bf_order_list_activity() {
  local path=/api/v1/review-orders result
  [ "$1" = qa ] && path=/api/v1/qa-orders
  result="$(bf_api_request GET "$path")" || return
  if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; return 0; fi
  printf '%s\n' "$result" | jq -r '
    if (.orders | length) == 0 then "No automations." else
    (["NAME","ENABLED","REPOSITORY","LAST ACTIVITY","OUTCOME","RUN","LAST CHECK","BY","RESULT","MESSAGE"],
     (.orders[] | [.name, (if .enabled then "enabled" elif .pauseReason then "paused" else "disabled" end),
       ([.host, .repository] | map(select(. != null and . != "")) | join("/")),
       (.lastActivityAt // "never"), (.lastOutcome // ""), (.lastRunId // ""),
       (.lastCheck | (.finishedAt // .startedAt // "none recorded"), (if .trigger == "run_now" then "Run now" else .trigger // "" end), (.result // ""), (.message // ""))])) | @tsv end,
    (if (.activityUnavailable // "") != "" then "Last activity unavailable: \(.activityUnavailable)" else empty end),
    (.halted // empty | "Not running: \(.message) Enabled automations run again after: \(.resume)")'
}

# bf_order_runs qa-NAME [--limit N] — the QA runs one automation started, newest first.
bf_order_runs() {
  local name="${1:-}" limit=50 result usage='usage: qa-order runs qa-NAME [--limit 1-100] [--json]'
  if ! [[ "$name" =~ ^qa-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$ ]]; then printf '%s\n' "$usage" >&2; return 2; fi
  shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --limit)
        if [ "$#" -lt 2 ] || ! [[ "$2" =~ ^[0-9]{1,3}$ ]] || [ "$2" -lt 1 ] || [ "$2" -gt 100 ]; then
          printf '%s\n' "$usage" >&2; return 2
        fi
        limit="$2"; shift 2 ;;
      *) printf '%s\n' "$usage" >&2; return 2 ;;
    esac
  done
  result="$(bf_api_request GET "/api/v1/qa-orders/$name/runs?limit=$limit")" || return
  if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; return 0; fi
  printf '%s\n' "$result" | jq -r '
    if (.runs | length) == 0 then "No runs yet." else
    (["RUN","OUTCOME","STARTED","FINISHED","CHANGE","SUMMARY"],
     (.runs[] | [.id, .outcome, .startedAt, (.finishedAt // ""), (.changeUrl // (.changeNumber // "" | tostring)), (.summary // "")])) | @tsv end'
}
