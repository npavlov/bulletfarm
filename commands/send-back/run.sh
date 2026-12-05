#!/usr/bin/env bash
set -euo pipefail
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
note=""
if [ "$#" -eq 3 ] && [ "$2" = --note ]; then note="$3"
elif [ "$#" -ne 1 ]; then cat "$dir/help.md" >&2; exit 2; fi
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
result="$(ruby --disable-gems "$dir/../../lib/design-flow.rb" send-back "$city" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$1" "$note")"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else printf '%s\n' "$result" | jq -r '"Run \(.run_id): \(.phase) (design revision \(.plan_generation))"'; fi
