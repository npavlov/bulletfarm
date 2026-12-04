#!/usr/bin/env bash
set -euo pipefail
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
args=()
if [ "$#" -eq 3 ] && [ "$2" = --if-sha256 ]; then args=("$3")
elif [ "$#" -ne 1 ]; then cat "$dir/help.md" >&2; exit 2; fi
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
result="$(ruby --disable-gems "$dir/../../lib/design-flow.rb" approve "$city" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$1" ${args[@]+"${args[@]}"} )"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else printf '%s\n' "$result" | jq -r '"Run \(.run_id): \(.phase) (\(.design_commit))"'; fi
