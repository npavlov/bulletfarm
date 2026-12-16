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
start="$(git -C "$BULLETFARM_RIG_DIR" rev-parse HEAD)"
make_run() {
  bf_worktree_run "$BULLETFARM_RIG_DIR" "$BULLETFARM_WORKTREE_BASE" "$1" main "$start" >/dev/null || exit 1
}
for id in example-a example-b; do make_run "$id"; done
bf_worktree_unit "$BULLETFARM_RIG_DIR" "$BULLETFARM_WORKTREE_BASE" example-a notes >/dev/null || exit 1
cat > "$GC_BIN" <<'FAKE'
#!/bin/bash
case " $* " in
  *" bd list "*) echo '[{"id":"example-a","status":"closed","issue_type":"convoy"}]' ;;
  *" bd show example-a "*)
    number='"bf.pr_number":7,'
    [ "${BF_TEST_IDENTITY:-}" != missing ] || number=''
    printf '[{"id":"example-a","status":"%s","issue_type":"convoy","metadata":{"bf.flow":"%s","bf.rig":"demo",%s"bf.pr_url":"https://forge.invalid/changes/7","bf.target":"main","bf.published_head":"%s","bf.forge":"%s","bf.forge_repo":"example-org/widgets","bf.forge_host":"fixture.invalid"}}]\n' \
      "${BF_TEST_LIVE_STATUS:-closed}" "${BF_TEST_FLOW:-full}" "$number" "$BF_TEST_START" "${BF_TEST_FORGE:-github}"
    ;;
  *) exit 2 ;;
esac
FAKE
cat > "$T_SCRATCH/gh" <<'FAKE'
#!/bin/bash
[ "${BF_TEST_PR_STATE:-open}" != unknown ] || exit 1
state="${BF_TEST_PR_STATE:-open}"; merged=null
[ "$state" != merged ] || merged='"2026-12-05T12:00:00Z"'
printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n\r\n'
printf '{"number":7,"html_url":"https://forge.invalid/changes/7","state":"%s","merged_at":%s,"draft":false,"head":{"ref":"%s","sha":"%s"},"base":{"ref":"main"}}\n' \
  "$state" "$merged" "${BF_TEST_SOURCE:-bulletfarm/run-example-a}" "$BF_TEST_START"
FAKE
cat > "$T_SCRATCH/glab" <<'FAKE'
#!/bin/bash
[ "${BF_TEST_PR_STATE:-open}" != unknown ] || exit 1
printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n\r\n'
case " $* " in
  *"/diffs"*) printf '[]\n' ;;
  *)
    state="${BF_TEST_PR_STATE:-open}"; [ "$state" != open ] || state=opened
    printf '{"iid":7,"web_url":"https://forge.invalid/changes/7","state":"%s","draft":false,"source_branch":"%s","target_branch":"main","sha":"%s"}\n' \
      "$state" "${BF_TEST_SOURCE:-bulletfarm/run-example-a}" "$BF_TEST_START"
    ;;
esac
FAKE
chmod +x "$GC_BIN" "$T_SCRATCH/gh" "$T_SCRATCH/glab"
export PATH="$T_SCRATCH:$PATH" BF_TEST_START="$start"
action() { "$T_ROOT/bin/bulletfarm" worktree "$@"; }
t_status "approved open change is not stale" 0 action list-stale --json
t_eq "open change omitted" 0 "$(jq '.worktrees|length' <<< "$T_OUT")"
t_status "an open change is not stale, so keeping it is no failure" 0 action clean-stale
t_eq "cleanup reports the run it retained" 'Retained run example-a: the recorded PR/MR is not a matching merged change' "$T_OUT"
t_status "open run worktree retained" 0 test -d "$BULLETFARM_WORKTREE_BASE/example-a/run"
t_status "open unit worktree retained" 0 test -d "$BULLETFARM_WORKTREE_BASE/example-a/units/notes"
t_status "unknown forge state retains assignments" 0 env BF_TEST_PR_STATE=unknown "$T_ROOT/bin/bulletfarm" worktree clean-stale
t_contains "unknown forge state is reported" 'Retained run example-a: forge merge state is unavailable' "$T_OUT"
t_status "unknown state worktree retained" 0 test -d "$BULLETFARM_WORKTREE_BASE/example-a/run"
t_status "closed unmerged change retains assignments" 0 env BF_TEST_PR_STATE=closed "$T_ROOT/bin/bulletfarm" worktree clean-stale
t_status "closed unmerged worktree retained" 0 test -d "$BULLETFARM_WORKTREE_BASE/example-a/run"
t_status "mismatched source retains merged change" 0 env BF_TEST_PR_STATE=merged BF_TEST_SOURCE=bulletfarm/run-other "$T_ROOT/bin/bulletfarm" worktree clean-stale
t_status "mismatched source worktree retained" 0 test -d "$BULLETFARM_WORKTREE_BASE/example-a/run"
t_status "incomplete identity retains merged change" 0 env BF_TEST_PR_STATE=merged BF_TEST_IDENTITY=missing "$T_ROOT/bin/bulletfarm" worktree clean-stale
t_contains "incomplete identity is reported" 'Retained run example-a: its published PR/MR identity is incomplete' "$T_OUT"
t_status "incomplete identity worktree retained" 0 test -d "$BULLETFARM_WORKTREE_BASE/example-a/run"
t_status "reopened run skipped" 0 env BF_TEST_LIVE_STATUS=open "$T_ROOT/bin/bulletfarm" worktree clean-stale
t_status "reopened run retained" 0 test -d "$BULLETFARM_WORKTREE_BASE/example-a/run"
t_status "merged GitHub change cleans assignments" 0 env BF_TEST_PR_STATE=merged "$T_ROOT/bin/bulletfarm" worktree clean-stale
t_status "merged GitHub run removed" 1 test -d "$BULLETFARM_WORKTREE_BASE/example-a/run"
mkdir -p "$BULLETFARM_WORKTREE_BASE/example-a/units"
t_status "a run whose checkout is gone is skipped" 0 env BF_TEST_IDENTITY=missing "$T_ROOT/bin/bulletfarm" worktree clean-stale
t_eq "and not reported as retained" '' "$T_OUT"
t_status "unclosed run kept" 0 test -d "$BULLETFARM_WORKTREE_BASE/example-b/run"

make_run example-a
bf_worktree_unit "$BULLETFARM_RIG_DIR" "$BULLETFARM_WORKTREE_BASE" example-a notes >/dev/null || exit 1
printf 'local note\n' > "$BULLETFARM_WORKTREE_BASE/example-a/units/notes/note"
t_status "merged GitLab direct change preserves local edits" 1 env BF_TEST_FORGE=gitlab BF_TEST_FLOW=direct BF_TEST_PR_STATE=merged "$T_ROOT/bin/bulletfarm" worktree clean-stale
t_contains "a listed checkout that stays is the failure" "local files remain at $BULLETFARM_WORKTREE_BASE/example-a/units/notes" "$T_OUT"
t_eq "local edit survived merged sweep" 'local note' "$(cat "$BULLETFARM_WORKTREE_BASE/example-a/units/notes/note")"
t_status "list marks what cleanup keeps" 0 env BF_TEST_FORGE=gitlab BF_TEST_FLOW=direct BF_TEST_PR_STATE=merged "$T_ROOT/bin/bulletfarm" worktree list-stale --json
t_contains "kept unit names its local files" "local files remain at $BULLETFARM_WORKTREE_BASE/example-a/units/notes" \
  "$(jq -r '.worktrees[] | select(.unit_id=="notes") | .kept_reason' <<< "$T_OUT")"
t_eq "kept unit keeps its run" 'its unit notes is kept, so the run checkout stays too' \
  "$(jq -r '.worktrees[] | select(.unit_id=="") | .kept_reason' <<< "$T_OUT")"
rm -f "$BULLETFARM_WORKTREE_BASE/example-a/units/notes/note"
git -C "$BULLETFARM_WORKTREE_BASE/example-a/run" -c user.name=Demo -c user.email=demo@example.test commit --allow-empty -qm unpublished
t_status "list marks an unpublished run tip" 0 env BF_TEST_FORGE=gitlab BF_TEST_FLOW=direct BF_TEST_PR_STATE=merged "$T_ROOT/bin/bulletfarm" worktree list-stale --json
t_eq "removable unit has no kept reason" 'null' "$(jq -c '.worktrees[] | select(.unit_id=="notes") | .kept_reason' <<< "$T_OUT")"
t_eq "unpublished tip is kept" 'the tip of bulletfarm/run-example-a has no recorded remote copy; publish or archive your work before cleanup' \
  "$(jq -r '.worktrees[] | select(.unit_id=="") | .kept_reason' <<< "$T_OUT")"
git -C "$BULLETFARM_WORKTREE_BASE/example-a/run" reset -q --hard HEAD~1
t_status "merged GitLab direct change cleans assignments" 0 env BF_TEST_FORGE=gitlab BF_TEST_FLOW=direct BF_TEST_PR_STATE=merged "$T_ROOT/bin/bulletfarm" worktree clean-stale
t_status "merged GitLab run removed" 1 test -d "$BULLETFARM_WORKTREE_BASE/example-a/run"
t_done
