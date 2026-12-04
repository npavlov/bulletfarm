#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/run-inspect.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
run=
options=()
for arg in "$@"; do
  case "$arg" in
    --progress-only) options=(--progress-only) ;;
    *) [ -z "$run" ] && [[ "$arg" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { cat "$dir/help.md" >&2; exit 2; }; run="$arg" ;;
  esac
done
[ -n "$run" ] || { cat "$dir/help.md" >&2; exit 2; }
result="$(bf_run_inspect ${options[@]+"${options[@]}"} "$run")"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else
  jq -r '"\(.run.id)  \(.run.title)  [\(.phase // .run.status)]",
    (if .flow then "Flow: \(.flow)" else empty end),
    (if .mode then "Dispatch mode: \(.mode)" else empty end),
    "Tokens: \(.tokens // "unrecorded")", (.proposalUrl // empty),
    (if .design then "\nDesign\n\(.design)" else empty end),
    (.units[] | "Unit  \(.id)  \(.status)  \(.title)",
      (if .implementationRole then "  Specialist: \(.implementationRole)  Tester: \(if .tester then "assigned" else "omitted" end)" else empty end)),
    (.gates[]? | "Gate  \(.unit // "") \(.step)  attempt \(.attempt)  \(.outcome // .status)",
       (if .controlId then "Gate control: \(.controlId)" else empty end),
       (if .operator then "Operator: \(.operator)  \(.operatorAction)  \(.operatorReason // "")" else empty end),
       (.stdout // empty), (.stderr // empty), (if .truncated then "[output truncated]" else empty end))' <<< "$result"
fi
