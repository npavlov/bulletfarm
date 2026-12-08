. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/worktree.sh"
t_scratch
export BULLETFARM_RIG=demo BULLETFARM_RIG_DIR="$T_SCRATCH/rig" BULLETFARM_WORKTREE_BASE="$T_SCRATCH/work trees" BULLETFARM_CITY_DIR="$T_SCRATCH/city"
mkdir -p "$BULLETFARM_CITY_DIR" "$T_SCRATCH/bin"
touch "$BULLETFARM_CITY_DIR/city.toml"
git init -q --bare --initial-branch=main "$T_SCRATCH/remote"
git clone -q "$T_SCRATCH/remote" "$BULLETFARM_RIG_DIR"
git -C "$BULLETFARM_RIG_DIR" -c user.name=Demo -c user.email=demo@example.test commit --allow-empty -qm first
git -C "$BULLETFARM_RIG_DIR" push -q origin main
worktree="$(bf_worktree_run "$BULLETFARM_RIG_DIR" "$BULLETFARM_WORKTREE_BASE" run-a main "$(git -C "$BULLETFARM_RIG_DIR" rev-parse HEAD)")" || exit 1
export BF_TMUX_LOG="$T_SCRATCH/tmux.log"
cat > "$T_SCRATCH/bin/tmux" <<'FAKE'
#!/bin/sh
case "$1" in
  has-session) test -f "$BF_TMUX_LOG" ;;
  display-message)
    case "$5" in *session_attached*) echo 2 ;; *socket_path*) echo /tmp/tmux-demo/default ;; esac ;;
  *) printf '%s\n' "$@" >> "$BF_TMUX_LOG" ;;
esac
FAKE
for program in claude codex-wrapper fake-ide; do
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s/%s.args"\n' "$T_SCRATCH" "$program" > "$T_SCRATCH/bin/$program"
done
chmod +x "$T_SCRATCH/bin/"*
export PATH="$T_SCRATCH/bin:$PATH"
unset TMUX BULLETFARM_IDE
terminal() { "$T_ROOT/bin/bulletfarm" terminal "$@"; }
t_status "host shell attaches" 0 terminal run-a
t_contains "starts at verified worktree" "$worktree" "$(cat "$BF_TMUX_LOG")"
t_contains "plain tmux attachment" attach-session "$(cat "$BF_TMUX_LOG")"
TMUX=inside t_status "reuse within tmux" 0 terminal run-a
t_contains "switches existing client" switch-client "$(cat "$BF_TMUX_LOG")"
t_eq "one session" 1 "$(grep -c '^new-session$' "$BF_TMUX_LOG")"
t_status "unknown run" 1 terminal missing-run
t_status "path as run ID refused" 2 terminal ../outside

# --json prepares the session for the local panel and never attaches.
: > "$BF_TMUX_LOG"
t_status "session for the panel" 0 terminal run-a --json
key="$(printf '%s' "$worktree" | git hash-object --stdin)"
session="bulletfarm-run-a-${key:0:12}"
t_contains "names the CLI session" "\"session\":\"$session\"" "$T_OUT"
t_contains "reports the socket" '"socket":"/tmp/tmux-demo/default"' "$T_OUT"
t_contains "reports attached clients" '"attached":2' "$T_OUT"
t_not_contains "does not attach" attach-session "$(cat "$BF_TMUX_LOG")"
t_status "missing run as JSON" 1 terminal missing-run --json
t_contains "names the missing worktree" '"code":"no_worktree"' "$T_OUT"

# Launchers open a selected window in the worktree.
t_status "shell launcher" 0 terminal run-a --open shell --json
t_contains "new shell window" "new-window
-t
=$session:
-n
shell
-c
$worktree" "$(cat "$BF_TMUX_LOG")"
t_status "claude launcher" 0 terminal run-a --open claude --json
t_contains "harness window" "-n
claude" "$(cat "$BF_TMUX_LOG")"
t_contains "harness from PATH" "$T_SCRATCH/bin/claude" "$(cat "$BF_TMUX_LOG")"
t_not_contains "no model flag" "--model" "$(cat "$BF_TMUX_LOG")"
printf '[providers.codex]\nbase = "builtin:codex"\ncommand = "absent-harness"\n' > "$BULLETFARM_CITY_DIR/providers.toml"
t_status "codex not installed" 1 terminal run-a --open codex --json
t_contains "names the missing harness" '"code":"harness_missing"' "$T_OUT"
printf '[providers.codex]\nbase = "builtin:codex"\ncommand = "codex-wrapper --flag"\n' > "$BULLETFARM_CITY_DIR/providers.toml"
t_status "codex from the provider seam" 0 terminal run-a --open=codex --json
t_contains "provider command" "$T_SCRATCH/bin/codex-wrapper" "$(cat "$BF_TMUX_LOG")"
t_not_contains "provider arguments are not taken" "--flag" "$(cat "$BF_TMUX_LOG")"
t_status "unknown launcher" 2 terminal run-a --open editor

# The IDE opens on the worktree folder without tmux.
: > "$BF_TMUX_LOG"
if ! command -v antigravity >/dev/null && ! command -v code >/dev/null; then
  t_status "no IDE installed" 1 terminal run-a --open ide --json
  t_contains "names the missing IDE" '"code":"ide_missing"' "$T_OUT"
fi
BULLETFARM_IDE=fake-ide t_status "configured IDE" 0 terminal run-a --open ide
t_eq "IDE opens the worktree" "$worktree" "$(cat "$T_SCRATCH/fake-ide.args")"
t_eq "no tmux for the IDE" "" "$(cat "$BF_TMUX_LOG")"
BULLETFARM_IDE=absent-ide t_status "configured IDE missing" 1 terminal run-a --open ide
t_done
