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
for arg in "$@"; do
  case "$arg" in
    --features-only) features=1 ;;
    --include-completed) completed=1 ;;
    *) cat "$dir/help.md" >&2; exit 2 ;;
  esac
done
[ "$completed" = 0 ] || [ "$features" = 1 ] || { cat "$dir/help.md" >&2; exit 2; }
options=()
[ "$features" = 0 ] || options+=(--features-only)
[ "$completed" = 0 ] || options+=(--include-completed)
result="$(bf_run_inspect ${options[@]+"${options[@]}"})"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else
  jq -r 'if (.runs|length)==0 then "No active runs." else
    (["RUN","TYPE","STATUS","PROGRESS","SOURCE","TITLE"], (.runs[] | [.id,(.kind // "legacy"),.status,"\(.progress.closed)/\(.progress.total)",(.source // "unrecorded"),.title])) | @tsv end' <<< "$result"
fi
