#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
case "${1:-}" in
  bash|zsh)
    [ "$#" -eq 1 ] || { cat "$dir/help.md" >&2; exit 2; }
    cat "$dir/complete.$1"
    ;;
  candidates)
    shift
    [ "$#" -ge 1 ] || exit 2
    exec /bin/bash "$dir/candidates.sh" "$@"
    ;;
  *) cat "$dir/help.md" >&2; exit 2 ;;
esac
