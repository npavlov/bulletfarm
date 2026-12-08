#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
. "$dir/../../lib/worktree.sh"
. "$dir/../../lib/host-terminal.sh"
. "$dir/../../lib/tiers.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi

# fail STATUS CODE MESSAGE — report a failure, as a JSON envelope with --json.
fail() {
  if [ "$BF_JSON" = 1 ]; then
    printf '{"ok":false,"error":{"code":%s,"message":%s}}\n' "$(bf_json_str "$2")" "$(bf_json_str "$3")"
  fi
  bf_err "terminal: $3"
  exit "$1"
}

desktop=0 open="" run=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --desktop) desktop=1 ;;
    --open=*) open="${1#--open=}" ;;
    --open) [ "$#" -gt 1 ] || fail 2 usage '--open needs shell, claude, codex or ide'
            open="$2"; shift ;;
    -*) fail 2 usage "unknown option: $1" ;;
    *) [ -z "$run" ] || { cat "$dir/help.md" >&2; exit 2; }
       run="$1" ;;
  esac
  shift
done
[ -n "$run" ] || { cat "$dir/help.md" >&2; exit 2; }
case "$open" in ""|shell|claude|codex|ide) ;; *) fail 2 usage "--open must be shell, claude, codex or ide, not $open" ;; esac
if [ "$desktop" = 1 ] && [ "$BF_JSON" = 1 ]; then fail 2 usage '--desktop and --json cannot be combined'; fi
if [ "$desktop" = 1 ] && [ "$open" = ide ]; then fail 2 usage '--desktop opens tmux; use --open ide alone'; fi
[[ "$run" =~ ^[a-z0-9][a-z0-9-]*$ ]] || fail 2 bad_run "invalid run id: $run"
city="$(bf_city_dir)" && bf_resolve_rig "$city" || fail 2 no_rig 'cannot resolve the city or rig'
path="$(_bf_worktree_path "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$run/run")" || fail 1 no_worktree "no assigned worktree for $run"
_bf_worktree_owned "$BF_RIG_DIR" "$path" "bulletfarm/run-$run" || fail 1 no_worktree "no assigned worktree for $run"

# A desktop IDE opens on the worktree folder; it needs no tmux session.
# BULLETFARM_IDE names the program; otherwise the first installed of
# antigravity and code is used.
if [ "$open" = ide ]; then
  if [ -n "${BULLETFARM_IDE:-}" ]; then
    ide="$(command -v "$BULLETFARM_IDE")" || fail 1 ide_missing "BULLETFARM_IDE=$BULLETFARM_IDE is not installed"
  else
    ide="$(command -v antigravity || command -v code)" || fail 1 ide_missing 'no desktop IDE found: install antigravity or code, or set BULLETFARM_IDE'
  fi
  "$ide" "$path" </dev/null >/dev/null 2>&1 || fail 1 ide_failed "$(basename "$ide") could not open $path"
  if [ "$BF_JSON" = 1 ]; then
    printf '{"ok":true,"run":%s,"worktree":%s,"opened":"ide","program":%s}\n' \
      "$(bf_json_str "$run")" "$(bf_json_str "$path")" "$(bf_json_str "$(basename "$ide")")"
  else
    printf 'Opened %s on %s\n' "$(basename "$ide")" "$path"
  fi
  exit 0
fi

tmux="$(command -v tmux)" || fail 2 tmux_missing 'install tmux and try again'
# A city can host several rigs, and another city can use the same bead IDs.
key="$(printf '%s' "$path" | git hash-object --stdin)" || exit 2
session="bulletfarm-$run-${key:0:12}"
created=0
if ! tmux has-session -t "=$session" 2>/dev/null; then
  if tmux new-session -d -s "$session" -n shell -c "$path"; then created=1
  else tmux has-session -t "=$session" 2>/dev/null || fail 1 terminal_unavailable "could not start tmux session $session"; fi
fi

# A launcher opens a new window, selected, in the run worktree. A new session
# already starts in a shell window. A harness runs its own program from the
# provider seam (no model flags); its window keeps a shell once it exits. The
# window drops variables that would make it look like a Gas City agent or a
# nested harness session: it is the operator's own.
case "$open" in
  shell)
    [ "$created" = 1 ] || tmux new-window -t "=$session:" -n shell -c "$path" ||
      fail 1 terminal_unavailable "could not open a shell window in $session" ;;
  claude|codex)
    program="$(bf_harness_command "$city/providers.toml" "$open")"
    resolved="$(command -v "$program")" || fail 1 harness_missing "$program is not installed on this host"
    # shellcheck disable=SC2016 # expanded by the window's own shell
    tmux new-window -t "=$session:" -n "$open" -c "$path" /bin/sh -c '
      for v in $(env | sed -n "s/^\(GC_[A-Za-z0-9_]*\)=.*/\1/p") CLAUDECODE CLAUDE_CODE_ENTRYPOINT; do unset "$v"; done
      "$1"
      exec "${SHELL:-/bin/sh}"' sh "$resolved" ||
      fail 1 terminal_unavailable "could not open a $open window in $session" ;;
esac

if [ "$BF_JSON" = 1 ]; then
  attached="$(tmux display-message -p -t "=$session:" '#{session_attached}' 2>/dev/null)"
  socket="$(tmux display-message -p -t "=$session:" '#{socket_path}' 2>/dev/null)"
  case "$attached" in ''|*[!0-9]*) attached=0 ;; esac
  printf '{"ok":true,"run":%s,"session":%s,"worktree":%s,"tmux":%s,"socket":%s,"attached":%s,"opened":%s}\n' \
    "$(bf_json_str "$run")" "$(bf_json_str "$session")" "$(bf_json_str "$path")" "$(bf_json_str "$tmux")" \
    "$(bf_json_str "$socket")" "$attached" "$(bf_json_str "$open")"
elif [ "$desktop" = 1 ]; then
  bf_terminal_desktop "$city" "$tmux" attach-session -t "=$session" || exit 1
  printf 'Opened %s\n' "$session"
elif [ -n "${TMUX:-}" ]; then
  exec tmux switch-client -t "=$session"
else
  exec tmux attach-session -t "=$session"
fi
