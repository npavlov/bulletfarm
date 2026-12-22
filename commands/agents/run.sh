#!/usr/bin/env bash
set -euo pipefail
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
pack="$(cd "$dir/../.." && pwd -P)"
. "$pack/lib/cli.sh"
. "$pack/lib/city-dir.sh"
. "$pack/lib/rig-dir.sh"
. "$pack/lib/host-terminal.sh"
. "$pack/lib/cc-binary.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
bad() { cat "$dir/help.md" >&2; exit 2; }
desktop=0
if [ "${1:-}" = --desktop ]; then desktop=1; shift; fi
# fail STATUS CODE MESSAGE — report why attach cannot, as a JSON envelope with --json.
fail() {
  if [ "$BF_JSON" = 1 ]; then
    printf '{"ok":false,"error":{"code":%s,"message":%s}}\n' "$(bf_json_str "$2")" "$(bf_json_str "$3")"
  fi
  bf_err "agents: $3"
  exit "$1"
}
run=""
action="${1:-list}"
if [ "$#" -gt 0 ]; then shift; fi
case "$action" in
  list)
    if [ "$#" -eq 2 ] && [ "$1" = --run ]; then
      [[ "$2" =~ ^[a-z0-9][a-z0-9-]*$ ]] || bad
      run="$2"
    elif [ "$#" -gt 0 ]; then
      [ "$#" -eq 2 ] && [ "$1" = --state ] || bad
      shift
      case "$1" in active|asleep|suspended|start-pending|creating|draining|failed-create|archived|quarantined|closed|all) ;; *) bad ;; esac
    fi ;;
  show|stop|attach) [ "$#" -eq 1 ] && [[ "$1" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] || bad ;;
  *) bad ;;
esac
if [ "$desktop" = 1 ] && [ "$action" != attach ]; then bad; fi
if [ "$desktop" = 1 ] && [ "$BF_JSON" = 1 ]; then bad; fi
city="$(bf_city_dir)" && rig="$(bf_rig_name "$city")" || exit 2
binary="$(bf_cc_binary)" || { bf_cc_missing agents; exit 2; }
if [ "$action" = attach ]; then
  agent="$("$binary" agents -city "$city" -rig "$rig" terminal-target "$1")" || fail 1 terminal_unavailable "no running agent session $1 on this rig"
  session="$(jq -er --arg id "$1" --arg rig "$rig" 'select(.id == $id and .rig == $rig and .state == "active") | .sessionName | strings | select(test("^[A-Za-z0-9_-]+$"))' <<< "$agent")" || fail 1 terminal_unavailable 'expected a live tmux session on this rig'
  tmux="$(command -v tmux)" || fail 2 tmux_missing 'install tmux and try again'
  # Gas City uses the effective workspace name unless the city overrides its socket.
  socket="$("${GC_BIN:-gc}" --city "$city" config show --json | jq -er --arg fallback "$(basename "$city")" '
    [.config.Session.Socket, .config.Workspace.Name, $fallback] | map(select(type=="string" and length>0)) | first')" || fail 1 terminal_unavailable 'cannot read the city tmux socket'
  [[ "$socket" != */* && "$socket" != . && "$socket" != .. ]] || fail 1 terminal_unavailable 'invalid city tmux socket'
  target="$(tmux -L "$socket" display-message -p -t "=$session:" '#{session_id}')" || fail 1 terminal_unavailable 'the live tmux session is unavailable'
  [[ "$target" =~ ^\$[0-9]+$ ]] || fail 1 terminal_unavailable 'invalid tmux session ID'
  identity="$(tmux -L "$socket" show-environment -t "$target" GC_SESSION_ID)" || identity=""
  peer_city="$(tmux -L "$socket" show-environment -t "$target" GC_CITY_PATH)" || peer_city=""
  if [ "$identity" != "GC_SESSION_ID=$1" ] || [[ "$peer_city" != GC_CITY_PATH=/* ]] || ! [ "${peer_city#GC_CITY_PATH=}" -ef "$city" ]; then
    fail 1 terminal_unavailable 'tmux session identity or city has changed'
  fi
  if [ "$BF_JSON" = 1 ]; then
    # Attaches nothing: the panel's read-only console reads this session's
    # screen itself, without a tmux client.
    path="$(tmux -L "$socket" display-message -p -t "$target:" '#{socket_path}')" || fail 1 terminal_unavailable 'the live tmux session is unavailable'
    printf '{"ok":true,"agent":%s,"session":%s,"target":%s,"tmux":%s,"socket":%s}\n' "$(bf_json_str "$1")" "$(bf_json_str "$session")" \
      "$(bf_json_str "$target")" "$(bf_json_str "$tmux")" "$(bf_json_str "$path")"
  elif [ "$desktop" = 1 ]; then
    # The terminal may open later. Resolve ownership again inside that window.
    bf_terminal_desktop "$city" "$pack/bin/bulletfarm" --city "$city" --rig "$rig" agents attach "$1"
  else
    unset TMUX TMUX_PANE
    exec tmux -L "$socket" attach-session -E -r -t "$target"
  fi
  exit 0
fi
if [ -n "$run" ]; then
  result="$("$binary" agents -city "$city" -rig "$rig" run "$run")"
  if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
  # Running agents first, as the panel's Agents tab lists them.
  jq -r 'def setting(value; source): if (value // "") == "" then "Unknown" else value + " (" + source + ")" end;
    ([.agents[] | select(.running)] | length) as $running
    | (if $running == 0 then "No agent is running. The run waits for: \(.waitingFor)" else "\($running) running" end),
    (if (.agents | length) > 0 then
      (["SESSION","ROLE","UNIT","STEP","STATE","MODEL","EFFORT","STARTED","LAST ACTIVE"],
       (.agents[] | [.sessionId, .role, (.unitId // "-"), ((.step // "-") + (if (.attempt // 0) > 1 then " #\(.attempt)" else "" end)),
         (if .running then (.state // "running") else "finished" + (if (.result // "") == "" then "" else ": " + .result end) end),
         setting(.model; .modelSource), setting(.effort; .effortSource), (.startedAt // "-"), (.lastActiveAt // "-")])) | @tsv else empty end)' <<< "$result"
  exit 0
fi
result="$("$binary" agents -city "$city" -rig "$rig" "$action" "$@")"
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; exit 0; fi
case "$action" in
  # A model or effort is marked with where it was read: recorded or configured.
  list) jq -r 'def setting(value; source): if (value // "") == "" then "Unknown" else value + " (" + source + ")" end;
    if (.agents | length)==0 then "No agent sessions." else
    (["SESSION","ROLE","STATE","MODEL","EFFORT","RUN","UNIT"],
     (.agents[] | [.id,.role,.state,setting(.model; .modelSource),setting(.effort; .effortSource),.runId,.unitId])) | @tsv end' <<< "$result" ;;
  show) jq -r 'to_entries[] | select(.value != null and .value != "") | [.key,.value] | @tsv' <<< "$result" ;;
  stop) jq -r '[.id,.state] | @tsv' <<< "$result" ;;
esac
