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
  *) printf '%s\n' "$@" >> "$BF_TMUX_LOG" ;;
esac
FAKE
chmod +x "$T_SCRATCH/bin/tmux"
export PATH="$T_SCRATCH/bin:$PATH"
unset TMUX
terminal() { "$T_ROOT/bin/bulletfarm" terminal "$@"; }
t_status "host shell attaches" 0 terminal run-a
t_contains "starts at verified worktree" "$worktree" "$(cat "$BF_TMUX_LOG")"
t_contains "plain tmux attachment" attach-session "$(cat "$BF_TMUX_LOG")"
TMUX=inside t_status "reuse within tmux" 0 terminal run-a
t_contains "switches existing client" switch-client "$(cat "$BF_TMUX_LOG")"
t_eq "one session" 1 "$(grep -c '^new-session$' "$BF_TMUX_LOG")"
t_status "unknown run" 1 terminal missing-run
t_status "path as run ID refused" 2 terminal ../outside
t_done
