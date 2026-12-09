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
action="${1:-list}"
if [ "$#" -gt 0 ]; then shift; fi
case "$action" in
  list)
    if [ "$#" -gt 0 ]; then
      [ "$#" -eq 2 ] && [ "$1" = --state ] || bad
      shift
      case "$1" in active|asleep|suspended|start-pending|creating|draining|failed-create|archived|quarantined|closed|all) ;; *) bad ;; esac
    fi ;;
  show|stop|attach) [ "$#" -eq 1 ] && [[ "$1" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] || bad ;;
  *) bad ;;
esac
if [ "$desktop" = 1 ] && [ "$action" != attach ]; then bad; fi
if [ "$action" = attach ] && [ "$BF_JSON" = 1 ]; then bad; fi
city="$(bf_city_dir)" && rig="$(bf_rig_name "$city")" || exit 2
binary="$(bf_cc_binary)" || { bf_cc_missing agents; exit 2; }
if [ "$action" = attach ]; then
  agent="$("$binary" agents -city "$city" -rig "$rig" terminal-target "$1")"
  session="$(jq -er --arg id "$1" --arg rig "$rig" 'select(.id == $id and .rig == $rig and .state == "active") | .sessionName | strings | select(test("^[A-Za-z0-9_-]+$"))' <<< "$agent")" || { bf_err 'agents: expected a live tmux session on this rig'; exit 1; }
  command -v tmux >/dev/null || { bf_err 'agents: install tmux'; exit 2; }
  # Gas City uses the effective workspace name unless the city overrides its socket.
  socket="$("${GC_BIN:-gc}" --city "$city" config show --json | jq -er --arg fallback "$(basename "$city")" '
    [.config.Session.Socket, .config.Workspace.Name, $fallback] | map(select(type=="string" and length>0)) | first')"
  [[ "$socket" != */* && "$socket" != . && "$socket" != .. ]] || { bf_err 'agents: invalid city tmux socket'; exit 1; }
  target="$(tmux -L "$socket" display-message -p -t "=$session:" '#{session_id}')" || { bf_err 'agents: the live tmux session is unavailable'; exit 1; }
  [[ "$target" =~ ^\$[0-9]+$ ]] || { bf_err 'agents: invalid tmux session ID'; exit 1; }
  identity="$(tmux -L "$socket" show-environment -t "$target" GC_SESSION_ID)"
  peer_city="$(tmux -L "$socket" show-environment -t "$target" GC_CITY_PATH)"
  if [ "$identity" != "GC_SESSION_ID=$1" ] || [[ "$peer_city" != GC_CITY_PATH=/* ]] || ! [ "${peer_city#GC_CITY_PATH=}" -ef "$city" ]; then
    bf_err 'agents: tmux session identity or city has changed'; exit 1
  fi
  if [ "$desktop" = 1 ]; then
    # The terminal may open later. Resolve ownership again inside that window.
    bf_terminal_desktop "$city" "$pack/bin/bulletfarm" --city "$city" --rig "$rig" agents attach "$1"
  else
    unset TMUX TMUX_PANE
    exec tmux -L "$socket" attach-session -E -r -t "$target"
  fi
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
