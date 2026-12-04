#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
. "$dir/../../lib/worktree.sh"
. "$dir/../../lib/host-terminal.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "$BF_JSON" = 1 ]; then bf_err 'terminal does not support --json'; exit 2; fi
desktop=0
if [ "${1:-}" = --desktop ]; then desktop=1; shift; fi
if [ "$#" != 1 ]; then cat "$dir/help.md" >&2; exit 2; fi
run="$1"
_bf_worktree_id "$run" || exit 2
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
path="$(_bf_worktree_path "$BF_RIG_DIR" "$BF_WORKTREE_BASE" "$run/run")" || exit 1
_bf_worktree_owned "$BF_RIG_DIR" "$path" "bulletfarm/run-$run" || { bf_err "terminal: no assigned worktree for $run"; exit 1; }
command -v tmux >/dev/null || { bf_err 'terminal: install tmux and try again'; exit 2; }
# A city can host several rigs, and another city can use the same bead IDs.
key="$(printf '%s' "$path" | git hash-object --stdin)" || exit 2
session="bulletfarm-$run-${key:0:12}"
if ! tmux has-session -t "=$session" 2>/dev/null; then
  tmux new-session -d -s "$session" -n shell -c "$path" || tmux has-session -t "=$session" || exit 1
fi
if [ "$desktop" = 1 ]; then
  bf_terminal_desktop "$city" "$(command -v tmux)" attach-session -t "=$session" || exit 1
  printf 'Opened %s\n' "$session"
elif [ -n "${TMUX:-}" ]; then
  exec tmux switch-client -t "=$session"
else
  exec tmux attach-session -t "=$session"
fi
