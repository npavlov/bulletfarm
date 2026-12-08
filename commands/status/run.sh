#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/run-inspect.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
features=0
completed=0
finished=0
for arg in "$@"; do
  case "$arg" in
    --features-only) features=1 ;;
    --include-completed) completed=1 ;;
    --finished) finished=1 ;;
    *) cat "$dir/help.md" >&2; exit 2 ;;
  esac
done
[ "$completed" = 0 ] || [ "$features" = 1 ] || { cat "$dir/help.md" >&2; exit 2; }
[ "$finished" = 0 ] || [ "$features" = 0 ] || { cat "$dir/help.md" >&2; exit 2; }
options=()
[ "$features" = 0 ] || options+=(--features-only)
[ "$completed" = 0 ] || options+=(--include-completed)
[ "$finished" = 0 ] || options+=(--finished)
result="$(bf_run_inspect ${options[@]+"${options[@]}"})"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else
  # STATE is the run's confirmed current step, the same words as `show`, the
  # panel and MCP: "Integrate failed" when a step of its workflow failed.
  jq -r --arg none "$([ "$finished" = 1 ] && echo 'No finished runs.' || echo 'No active runs.')" \
    'if (.runs|length)==0 then $none else
    (["RUN","TYPE","STATE","PROGRESS","SOURCE","TITLE"], (.runs[] | [.id,(.kind // "legacy"),
      (.nextAction.currentStep // .status),"\(.progress.closed)/\(.progress.total)",(.source // "unrecorded"),.title])) | @tsv end' <<< "$result"
fi
