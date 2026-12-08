#!/usr/bin/env bash
set -euo pipefail
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
bf_rig_forge
export BF_DISPATCH_FORGE="$BF_FORGE_KIND"
export BF_DISPATCH_REPO="$BF_FORGE_REPOSITORY"
export BF_DISPATCH_HOST="$BF_FORGE_HOSTNAME"
exec ruby --disable-gems "$dir/dispatch.rb" "$city" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$BF_JSON" ${BF_ARGS[@]+"${BF_ARGS[@]}"}
