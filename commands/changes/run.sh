#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
. "$dir/../../lib/worktree.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
run=
path=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --path) [ "$#" -ge 2 ] || { cat "$dir/help.md" >&2; exit 2; }; path="$2"; shift 2 ;;
    --path=*) path="${1#--path=}"; shift ;;
    *) [ -z "$run" ] && [[ "$1" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { cat "$dir/help.md" >&2; exit 2; }; run="$1"; shift ;;
  esac
done
[ -n "$run" ] || { cat "$dir/help.md" >&2; exit 2; }
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
state="$("${GC_BIN:-gc}" --city "$city" --rig "$BF_RIG_NAME" bd show "$run" --json)" || exit 2
result="$(printf '%s' "$state" | ruby --disable-gems "$dir/changes.rb" "$run" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$path")" || exit 2
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else
  jq -r 'if .state == "worktree_unavailable" then "Run \(.runId): worktree unavailable."
    elif .state == "baseline_unavailable" then "Run \(.runId): baseline unavailable; this legacy run has no recorded implementation baseline."
    elif .state == "empty" then "Run \(.runId): no changes relative to \(.baseCommit)."
    else "Run \(.runId): changes relative to \(.baseCommit)",
      (.files[] | "\(.status)\t\(.path)\(if .oldPath != "" then " (from \(.oldPath))" else "" end)\(if .binary then " [binary]" else "" end)"),
      (if .selected then "\nPatch for \(.selected.path):\n\(.selected.patch)" else empty end) end' <<< "$result"
fi
