#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
. "$dir/../../lib/control-api.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
host=0
if [ "${1:-}" = --host-runtime ]; then host=1; shift; fi
expected=""
if [ "$host" = 1 ] && [ "$#" -eq 4 ] && [ "$3" = --expect-scope ]; then expected="$4"; set -- "$1" "$2"; fi
if [ "$#" -ne 2 ]; then cat "$dir/help.md" >&2; exit 2; fi
action="$1"; run="$2"
case "$action" in start) method=PUT ;; stop) method=DELETE ;; status) method=GET ;; *) cat "$dir/help.md" >&2; exit 2 ;; esac
[[ "$run" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { bf_err "env: invalid run ID"; exit 2; }

# When a city or rig is selected, bind the API request to that service
# scope. A generic invocation outside a city uses the service's active rig.
scope=""
if [ "$host" = 1 ] || [ -n "${BULLETFARM_CITY_DIR:-}${BULLETFARM_RIG:-}${BULLETFARM_RIG_DIR:-}${GC_CITY_PATH:-}${GC_CITY:-}" ] ||
   bf_city_dir >/dev/null 2>&1; then
  city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
  scope="$(ruby --disable-gems -rdigest -e 'print Digest::SHA256.hexdigest(File.realpath(ARGV[0]) + "\n" + ARGV[1])' "$city" "$BF_RIG_NAME")" || exit 2
fi
if [ "$host" = 0 ]; then
  path="/api/v1/runs/$run/environment"
  if [ -n "$scope" ]; then path="$path?scope=$scope"; fi
  result="$(BF_API_TIMEOUT=70 bf_api_request "$method" "$path")" || exit $?
  # A slow build goes on starting after the request was answered.
  if [ "$action" = start ]; then
    while [ "$(jq -r .state <<< "$result")" = starting ]; do
      sleep 2
      result="$(bf_api_request GET "$path")" || exit $?
    done
  fi
  if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else
    jq -r '[.runId,.state,.url,.message] | map(select(. != null and . != "")) | join("  ")' <<< "$result"
    jq -r '.log | select(. != null and . != "")' <<< "$result"
  fi
  if [ "$action" = start ] && [ "$(jq -r .state <<< "$result")" != running ]; then exit 1; fi
  exit 0
fi
if [ -n "$expected" ] && [ "$expected" != "$scope" ]; then
  bf_err 'env: this control center serves a different city or rig; select its loopback address with BULLETFARM_API_URL'
  exit 1
fi
. "$dir/../../lib/profile.sh"
. "$dir/../../lib/worktree.sh"
tree=""; profile="{}"
if [ "$action" = start ]; then
  convoy="$("${GC_BIN:-gc}" --city "$city" --rig "$BF_RIG_NAME" bd show "$run" --json)" || exit 1
  state="$(printf '%s' "$convoy" | jq -r --arg run "$run" 'if type=="array" then .[0] else . end |
    select(.id==$run and .issue_type=="convoy") | if .status=="closed" and (.metadata["bf.flow"] // "" | IN("full","direct")) then "finished" else .status end')" || exit 1
  case "$state" in
    open|in_progress|blocked) ;;
    # A finished feature builds while its change is open and its worktree exists.
    finished) ruby --disable-gems "$dir/../../lib/run-branch.rb" local-build "$city" "$BF_RIG_NAME" "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$run" || exit 1 ;;
    '') bf_err "env: no run $run on this rig"; exit 1 ;;
    *) bf_err "env: the run is finished, so it has no local build"; exit 1 ;;
  esac
  tree="$(_bf_worktree_path "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$run/run")" || exit 1
  _bf_worktree_owned "$BF_RIG_DIR" "$tree" "bulletfarm/run-$run" || { bf_err "env: no assigned run worktree"; exit 1; }
  profile="$(bf_profile_confirmed_json "$city" "$BF_RIG_NAME" "$tree")" || exit 1
  printf '%s' "$profile" | jq -e '.environment != null' >/dev/null || { bf_err 'env: the confirmed profile describes no local build; add an [environment] table to it'; exit 1; }
fi
printf '%s' "$profile" | ruby --disable-gems "$dir/preview.rb" "$action" "$city" "$BF_RIG_NAME" "$run" "$tree" "$BF_JSON"
