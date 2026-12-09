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
# A run whose result is recorded (a passed Code Review, a done AI Manual QA)
# is finished while its bead is still open: as in the panel, it belongs to the
# Harvest, not to the active runs. lib/panel-words.jq holds the panel's words.
words=(-L "$dir/../../lib")
if [ "$finished" = 1 ]; then
  open="$(bf_run_inspect)"
  result="$(jq -c "${words[@]}" --argjson open "$open" 'include "panel-words";
    (.runs | map(.id)) as $ids
    | .runs += [$open.runs[] | select((.id | IN($ids[]) | not) and (rw_phase(.; null) | rw_finished))]' <<< "$result")"
elif [ "$features" = 0 ]; then
  result="$(jq -c "${words[@]}" 'include "panel-words"; .runs |= map(select(rw_phase(.; null) | rw_finished | not))' <<< "$result")"
fi
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else
  # STATE and WAITING FOR are the panel's Runs list columns, in its words:
  # "Step failed" when a step of the workflow failed, "Gate decision" when a
  # gate waits for the operator.
  jq -r "${words[@]}" --arg none "$([ "$finished" = 1 ] && echo 'No finished runs.' || echo 'No active runs.')" \
    'include "panel-words";
    if (.runs|length)==0 then $none else
    (["RUN","TYPE","STATE","WAITING FOR","PROGRESS","SOURCE","TITLE"], (.runs[] | rw_phase(.; null) as $phase | [.id,(.kind | rw_kind_word),
      ($phase | rw_word),rw_waiting(.; $phase),"\(.progress.closed)/\(.progress.total)",(.source // "unrecorded"),.title])) | @tsv end' <<< "$result"
fi
