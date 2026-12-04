#!/usr/bin/env bash
set -euo pipefail
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
. "$dir/../../lib/rig-origin.sh"
bf_rig_origin "$BF_RIG_DIR"
export BF_DISPATCH_FORGE="${BF_RIG_FORGE:-$BF_ORIGIN_FORGE}"
export BF_DISPATCH_REPO="${BULLETFARM_FORGE_REPO:-$BF_ORIGIN_REPO}"
export BF_DISPATCH_HOST="${BF_RIG_FORGE_HOST:-$BF_ORIGIN_HOST}"
exec ruby --disable-gems "$dir/dispatch.rb" "$city" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$BF_JSON" ${BF_ARGS[@]+"${BF_ARGS[@]}"}
