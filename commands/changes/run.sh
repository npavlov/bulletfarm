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
context=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --path) [ "$#" -ge 2 ] || { cat "$dir/help.md" >&2; exit 2; }; path="$2"; shift 2 ;;
    --path=*) path="${1#--path=}"; shift ;;
    --context) [ "$#" -ge 2 ] || { cat "$dir/help.md" >&2; exit 2; }; context="$2"; shift 2 ;;
    --context=*) context="${1#--context=}"; shift ;;
    *) [ -z "$run" ] && [[ "$1" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { cat "$dir/help.md" >&2; exit 2; }; run="$1"; shift ;;
  esac
done
[ -n "$run" ] || { cat "$dir/help.md" >&2; exit 2; }
case "$context" in
  ''|all) ;;
  *[!0-9]*) echo "changes: --context takes 3 to 500 lines, or all" >&2; exit 2 ;;
  *) [ "${#context}" -le 3 ] && [ "$context" -ge 3 ] && [ "$context" -le 500 ] || { echo "changes: --context takes 3 to 500 lines, or all" >&2; exit 2; } ;;
esac
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
state="$("${GC_BIN:-gc}" --city "$city" --rig "$BF_RIG_NAME" bd show "$run" --json)" || exit 2
result="$(printf '%s' "$state" | ruby --disable-gems "$dir/changes.rb" "$run" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$path" "$context")" || exit 2
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else
  jq -r 'if .state == "worktree_unavailable" then "Run \(.runId): worktree unavailable."
    elif .state == "baseline_unavailable" then "Run \(.runId): baseline unavailable; this legacy run has no recorded implementation baseline."
    elif .state == "empty" then "Run \(.runId): no changes relative to \(.baseCommit)."
    else "Run \(.runId): changes relative to \(.baseCommit)\(if (.headCommit // "") != "" then " up to \(.headCommit[0:12])\(if (.branch // "") != "" then " on \(.branch)" else "" end) and the working tree" else "" end)",
      (if .totals then "\(.totals.files) files, +\(.totals.added) -\(.totals.removed); \([.files[] | select(.scope == "committed")] | length) committed, \([.files[] | select(.scope == "uncommitted")] | length) uncommitted, \([.files[] | select(.scope == "untracked")] | length) untracked" else empty end),
      (.files[] | "\(.status)\t\(if .binary then "binary" elif .added != null then "+\(.added) -\(.removed)" else "" end)\t\(.scope // "")\t\(.path)\(if .oldPath != "" then " (from \(.oldPath))" else "" end)"),
      (if .selected then "\nPatch for \(.selected.path):\n\(.selected.patch)" else empty end),
      (if .selected.truncated then "[patch truncated: the full patch has \(.selected.lines) lines; open the file in \(.worktree)]" else empty end) end' <<< "$result"
fi
