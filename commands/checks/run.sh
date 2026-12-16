#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
[ "$#" -le 1 ] && [[ "${1:-finished}" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { cat "$dir/help.md" >&2; exit 2; }
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
result="$(ruby --disable-gems "$dir/checks.rb" "$city" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" ${1+"$1"})" || exit 1
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else
  jq -r -L "$dir/../../lib" 'include "panel-words";
    if .runId then rw_checks_lines
    elif .runs == [] then "No finished run has published a change."
    else (["RUN", "CHECKS", "REVISION", "REASON"], (.runs[] | [.runId, (.checksState | rw_checks_word), .headSha[0:12], (.reason // "")]) | @tsv),
      (if .omitted > 0 then "\(.omitted) older runs were not read." else empty end) end' <<< "$result"
fi
