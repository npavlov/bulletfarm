#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/run-inspect.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
[ "$#" -eq 0 ] || { [ "$#" -eq 1 ] && [ "$1" = "--features-only" ]; } || { cat "$dir/help.md" >&2; exit 2; }
result="$(bf_run_inspect "$@")"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else
  jq -r 'if (.runs|length)==0 then "No active runs." else
    (["RUN","STATUS","PROGRESS","TITLE"], (.runs[] | [.id,.status,"\(.progress.closed)/\(.progress.total)",.title])) | @tsv end' <<< "$result"
fi
