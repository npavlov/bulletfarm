. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/worktree.sh"
t_scratch
export BULLETFARM_RIG=demo BULLETFARM_RIG_DIR="$T_SCRATCH/rig" BULLETFARM_WORKTREE_BASE="$T_SCRATCH/wt"
export BULLETFARM_CITY_DIR="$T_SCRATCH/city" GC_BIN="$T_SCRATCH/gc"
mkdir -p "$BULLETFARM_CITY_DIR"
touch "$BULLETFARM_CITY_DIR/city.toml"
git init -q --bare --initial-branch=main "$T_SCRATCH/remote.git"
git clone -q "$T_SCRATCH/remote.git" "$BULLETFARM_RIG_DIR"
git -C "$BULLETFARM_RIG_DIR" -c user.name=Demo -c user.email=demo@example.test commit --allow-empty -qm base
git -C "$BULLETFARM_RIG_DIR" push -q origin main
for id in example-a example-b; do
  bf_worktree_run "$BULLETFARM_RIG_DIR" "$BULLETFARM_WORKTREE_BASE" "$id" main >/dev/null || exit 1
done
bf_worktree_unit "$BULLETFARM_RIG_DIR" "$BULLETFARM_WORKTREE_BASE" example-a notes >/dev/null || exit 1
cat > "$GC_BIN" <<'FAKE'
#!/bin/bash
case " $* " in
  *" bd list "*) echo '[{"id":"example-a","status":"closed","issue_type":"convoy"}]' ;;
  *" bd show example-a "*) printf '[{"id":"example-a","status":"%s","issue_type":"convoy"}]\n' "${BF_TEST_LIVE_STATUS:-closed}" ;;
  *) exit 2 ;;
esac
FAKE
chmod +x "$GC_BIN"
action() { "$T_ROOT/bin/bulletfarm" worktree "$@"; }
t_status "list closed assignments" 0 action list-stale --json
t_eq "one unit and its run" 2 "$(jq '.worktrees|length' <<< "$T_OUT")"
t_status "reopened run skipped" 0 env BF_TEST_LIVE_STATUS=open "$T_ROOT/bin/bulletfarm" worktree clean-stale
t_status "reopened run retained" 0 test -d "$BULLETFARM_WORKTREE_BASE/example-a/run"
t_status "cleanup closed assignments" 0 action clean-stale
t_status "closed run removed" 1 test -d "$BULLETFARM_WORKTREE_BASE/example-a/run"
t_status "open run kept" 0 test -d "$BULLETFARM_WORKTREE_BASE/example-b/run"
t_done
