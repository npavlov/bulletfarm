#!/usr/bin/env bash
set -euo pipefail
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
[ "$#" -eq 1 ] || { cat "$dir/help.md" >&2; exit 2; }
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
result="$(ruby --disable-gems "$dir/../../lib/design-flow.rb" questions "$city" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$1")"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
printf '%s\n' "$result" | jq -r '
  "Run \(.run_id): questions \(.state) (\(.questions | length) asked, mode \(.mode))",
  (.questions[] | "\n\(.id). \(.question)\n   Why: \(.why)\n   Default: \(.default)" +
     (if .answer then "\n   Answer\(if .answer_source == "default" then " (default)" else "" end): \(.answer)" else "\n   Answer: waiting" end) +
     (if .original_answer then "\n   Corrected; it was: \(.original_answer)" else "" end)),
  (.corrections[] | select(.question | not) | if .spec then "\nSpec file changed: \(.spec)" else "\nFact: \(.text)" end),
  (if (.spec_changes | length) > 0 then "\nSpec changed with the answers: \(.spec_changes | join(", "))" else empty end)'
