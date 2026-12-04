#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
action=start
if [ "$#" -eq 2 ] && [ "$1" = reports ]; then action=reports; shift; fi
[ "$#" -eq 1 ] || { cat "$dir/help.md" >&2; exit 2; }
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
exec ruby --disable-gems "$dir/qa.rb" "$action" "$city" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$1" "$BF_JSON"
