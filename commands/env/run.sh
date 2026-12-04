#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
. "$dir/../../lib/profile.sh"
. "$dir/../../lib/worktree.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "$#" -ne 2 ]; then cat "$dir/help.md" >&2; exit 2; fi
action="$1"; run="$2"
case "$action" in start|stop|status) ;; *) cat "$dir/help.md" >&2; exit 2 ;; esac
_bf_worktree_id "$run" || exit 2
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
root="$city/.gc/bulletfarm/environments"
tree=""; profile="{}"
if [ "$action" = start ]; then
  tree="$(_bf_worktree_path "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$run/run")" || exit 1
  _bf_worktree_owned "$BF_RIG_DIR" "$tree" "bulletfarm/run-$run" || { bf_err "env: no assigned run worktree"; exit 1; }
  profile="$(bf_profile_confirmed_json "$city" "$BF_RIG_NAME" "$tree")" || exit 1
  printf '%s' "$profile" | jq -e '.environment != null' >/dev/null || { bf_err 'env: the confirmed profile has no preview configuration'; exit 1; }
  convoy="$("${GC_BIN:-gc}" --city "$city" --rig "$BF_RIG_NAME" bd show "$run" --json)" || exit 1
  printf '%s' "$convoy" | jq -e --arg run "$run" 'if type=="array" then .[0] else . end |
    .id==$run and .issue_type=="convoy" and (.status=="open" or .status=="in_progress" or .status=="blocked")' >/dev/null || { bf_err "env: expected an active convoy"; exit 1; }
fi
printf '%s' "$profile" | ruby --disable-gems "$dir/preview.rb" "$action" "$root" "$BF_RIG_NAME" "$run" "$tree" "$BF_JSON"
