#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
. "$dir/../../lib/worktree.sh"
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
  case "$(uname -s)" in
    Darwin)
      # Terminal runs a plain .command file and attaches on the host.
      scripts="$city/.gc/bulletfarm/terminals"
      mkdir -p "$scripts" || exit 1
      tempdir="$(mktemp -d "$scripts/open.XXXXXX")" || exit 1
      launcher="$tempdir/attach.command"
      {
        printf '#!/bin/bash\nrm -f %q\nrmdir %q\n' "$launcher" "$tempdir"
        printf 'exec %q attach-session -t %q\n' "$(command -v tmux)" "=$session"
      } > "$launcher" && chmod 700 "$launcher" && open -a Terminal "$launcher" || {
        rm -f "$launcher"; rmdir "$tempdir"; exit 1;
      }
      ;;
    Linux)
      if [ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then bf_err "terminal: no local graphical display; use bulletfarm terminal $run on the host"; exit 1; fi
      emulator="$(command -v x-terminal-emulator || command -v xterm)" || { bf_err 'terminal: install a local terminal emulator'; exit 1; }
      "$emulator" -e tmux attach-session -t "=$session" </dev/null >/dev/null 2>&1 &
      ;;
    *) bf_err "terminal: use bulletfarm terminal $run from a host shell"; exit 1 ;;
  esac
  printf 'Opened %s\n' "$session"
elif [ -n "${TMUX:-}" ]; then
  exec tmux switch-client -t "=$session"
else
  exec tmux attach-session -t "=$session"
fi
