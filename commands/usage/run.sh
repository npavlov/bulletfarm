#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/control-api.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "${1:-}" = report ]; then
  shift
  run=
  if [ "$#" -gt 0 ]; then run="$1"; shift; fi
  [ "$#" -eq 0 ] || { cat "$dir/help.md" >&2; exit 2; }
  target="/api/v1/usage/report"
  if [ -n "$run" ]; then target="$target?run=$(jq -rn --arg run "$run" '$run|@uri')"; fi
  result="$(bf_api_request GET "$target")"
  if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
  if [ -z "$run" ]; then
    printf '%s\n' "$result" | jq -r '(["FORMULA","RUNS","MEASURED","NEW TOKENS","CACHE READS","ELAPSED S","FIRST RESPONSE S","UNMEASURED RESPONSES","USD"],
      (.formulas[] | [.formula,.runs,.measuredRuns,(.usage.tokens - .usage.cacheRead),.usage.cacheRead,.elapsedSeconds,.handoffWaitSeconds,.unmeasuredHandoffs,
      (if .usage.costMicrousd==null then "Unpriced" else (.usage.costMicrousd / 1000000) end)])) | @tsv,
      (if (.cityAgents.observations // 0)>0 then "City agents (no run): \(.cityAgents.observations) observations, \(.cityAgents.tokens) tokens" else empty end),
      (if .unattributed.observations>0 then "Unattributed: \(.unattributed.observations) observations, \(.unattributed.tokens) tokens" else empty end),
      .handoffMethod'
  else
    # A run that ran several formulas names them all; each attempt names its own.
    printf '%s\n' "$result" | jq -r '(["RUN","FORMULA","NEW TOKENS","CACHE READS","ELAPSED S","USD"],
      (.execution | [.runId,(if .formula != "" then .formula else ([.agents[].formula // "" | select(. != "")] | unique | join(",")) end),
      (.usage.tokens - .usage.cacheRead),.usage.cacheRead,(.elapsedSeconds // "Unknown"),
      (if .usage.costMicrousd==null then "Unpriced" else (.usage.costMicrousd / 1000000) end)])) | @tsv'
    # Where the time went. The parts of each line add up to its ELAPSED S.
    printf '%s\n' "$result" | jq -r 'def parts: [.agentSeconds,.gateSeconds,.gcSeconds,.personSeconds,.unknownSeconds];
      .execution | if .timing then
        ((["STEP","UNIT","ROUND","ATTEMPTS","OUTCOME","ELAPSED S","AGENT S","GATE S","WAITING FOR GC S","WAITING FOR A PERSON S","UNKNOWN S"],
          (.timing.steps[] | [.step,.unit,.round,.attempts,.outcome,.elapsedSeconds] + parts),
          (.timing | ["Whole run","","","","",.elapsedSeconds] + parts)) | @tsv),
        (.timing.unknownReasons[]? | "Unknown: \(.)")
      else "Time by step: \(.timingReason // "" | if . == "" then "not available" else . end)" end'
    printf '%s\n' "$result" | jq -r '(["ATTEMPT","FORMULA","ROLE","MODEL","EFFORT","UNIT","OBSERVATIONS","NEW TOKENS","CACHE READS","FIRST RESPONSE S","EXECUTION S","TELEMETRY","USD"],
      (.execution.agents[] | [.attemptId,(.formula // ""),(.role + (if .sessionOverhead then " (session overhead)" else "" end)),.model,(if (.effort // "") == "" then "Not recorded" else .effort end),.unitId,.usage.observations,(.usage.tokens - .usage.cacheRead),.usage.cacheRead,
      (.handoffWaitSeconds // "Unknown"),(.executionSeconds // "Unknown"),.telemetryStatus,
      (if .usage.costMicrousd==null then "Unpriced" else (.usage.costMicrousd / 1000000) end)])) | @tsv'
  fi
  exit 0
fi
group=day
run=
from=
to=
effort=
day='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
while [ "$#" -gt 0 ]; do
  if [ "$#" -lt 2 ]; then cat "$dir/help.md" >&2; exit 2; fi
  case "$1" in
    --group) group="$2" ;;
    --run) run="$2" ;;
    --from) [[ "$2" =~ $day ]] || { cat "$dir/help.md" >&2; exit 2; }; from="$2" ;;
    --to) [[ "$2" =~ $day ]] || { cat "$dir/help.md" >&2; exit 2; }; to="$2" ;;
    --effort) [[ "$2" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || { cat "$dir/help.md" >&2; exit 2; }; effort="$2" ;;
    *) cat "$dir/help.md" >&2; exit 2 ;;
  esac
  shift 2
done
case "$group" in day|track|role|model|effort|run) ;; unit) [ -n "$run" ] || { cat "$dir/help.md" >&2; exit 2; } ;; *) cat "$dir/help.md" >&2; exit 2 ;; esac
query="group=$group"
if [ -n "$run" ]; then query="$query&run=$(jq -rn --arg run "$run" '$run|@uri')"; fi
if [ -n "$from" ]; then query="$query&from=$from"; fi
if [ -n "$to" ]; then query="$query&to=$to"; fi
if [ -n "$effort" ]; then query="$query&effort=$effort"; fi
result="$(bf_api_request GET "/api/v1/usage?$query")"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
printf '%s\n' "$result" | jq -r 'if length==0 then "No recorded usage." else
  (["ID","GROUP","TRACK","INPUT","OUTPUT","CACHE READ","CACHE WRITE","TOTAL","USD"],
   (.[] | [.key,(.label + (if .sessionOverhead then " (session overhead)" else "" end)),.track,.input,.output,.cacheRead,.cacheWrite,.tokens,
   (if .costMicrousd==null then "Unpriced" else (.costMicrousd / 1000000) end)])) | @tsv end'
