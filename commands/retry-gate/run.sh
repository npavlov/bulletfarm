#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
exec ruby --disable-gems "$dir/../../lib/gate-action.rb" retry "$city" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$BF_JSON" ${BF_ARGS[@]+"${BF_ARGS[@]}"}
