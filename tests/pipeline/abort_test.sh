# Cancel actual native work in a private city with a local-only Git remote.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then t_done; fi
t_scratch
city="$T_SCRATCH/city"; rig="$T_SCRATCH/rig"
export GC_HOME="$T_SCRATCH/gc-home" BULLETFARM_WORKTREE_BASE="$T_SCRATCH/trees"
mkdir -p "$GC_HOME"
git init -qb main "$rig" && git init -q --bare "$T_SCRATCH/origin" || exit 1
git -C "$rig" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm base || exit 1
git -C "$rig" remote add origin "$T_SCRATCH/origin" && git -C "$rig" push -q origin main || exit 1
"$T_ROOT/city/create.sh" --city "$city" --rig-name demo --rig-path "$rig" > "$T_SCRATCH/create.log" 2>&1 || { cat "$T_SCRATCH/create.log"; exit 1; }
trap 'gc stop "$city" >/dev/null 2>&1 || true; t_cleanup' EXIT
engine() { gc --city "$city" --rig demo "$@"; }
bf() { BULLETFARM_CITY_DIR="$city" BULLETFARM_RIG=demo "$T_ROOT/bin/bulletfarm" abort "$1" --json; }
field() { engine bd show "$1" --json | jq -r ".[0]$2"; }
feature() { engine bd create "$1" --type convoy --metadata '{"bf.flow":"direct","bf.rig":"demo","bf.phase":"implementing"}' --silent; }
main="$(feature 'Feature to stop')" && other="$(feature 'Independent feature')" || exit 1
gate="$city/.gc/abort-fixture-gate"
printf '#!/bin/sh\ntouch "%s"\n' "$T_SCRATCH/gate-invoked" > "$gate"
chmod +x "$gate"
cooked="$(engine formula cook bulletfarm-unit --attach "$main" --var implementer=demo/bulletfarm.implementer --var "unit_gate=$gate" --json)" || exit 1
worker="$(jq -er '.id_mapping["bulletfarm-unit.implement.iteration.1"]' <<< "$cooked")" || exit 1
root="$(jq -er '.root_id' <<< "$cooked")" || exit 1
engine bd update "$worker" --status deferred --set-metadata "bf.budget_run=$main" --set-metadata bf.budget_hold=true >/dev/null || exit 1
. "$T_ROOT/lib/worktree.sh"
run_tree="$(bf_worktree_run "$rig" "$BULLETFARM_WORKTREE_BASE" "$main" main "$(git -C "$rig" rev-parse refs/remotes/origin/main^{commit})")" || exit 1
dirty="$(bf_worktree_unit "$rig" "$BULLETFARM_WORKTREE_BASE" "$main" modified)" || exit 1
clean="$(bf_worktree_unit "$rig" "$BULLETFARM_WORKTREE_BASE" "$main" clean)" || exit 1
unpublished="$(bf_worktree_unit "$rig" "$BULLETFARM_WORKTREE_BASE" "$main" unpublished)" || exit 1
git -C "$unpublished" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm unpublished || exit 1
printf 'local draft\n' > "$dirty/change"
result="$(bf "$main")" || exit 1
t_eq 'run marked aborted' aborted "$(field "$main" '.metadata["bf.phase"]')"
t_eq 'workflow marked canceled' canceled "$(field "$root" '.metadata["gc.outcome"]')"
t_eq 'deferred subject canceled' closed "$(field "$worker" '.status')"
t_eq 'unrelated feature stays open' open "$(field "$other" '.status')"
t_status 'clean published worktree removed' 1 test -e "$clean"
t_eq 'untracked work retained' 'local draft' "$(cat "$dirty/change")"
t_eq 'unpublished commit retained' unpublished "$(git -C "$unpublished" log -1 --format=%s)"
t_eq 'three retained worktrees reported' 3 "$(jq -r '.retainedWorktrees|length' <<< "$result")"
t_status 'aborting an interrupted graph never executes its gate' 1 test -e "$T_SCRATCH/gate-invoked"
t_status 'repeated abort retries guarded cleanup' 0 bf "$main"
# The city was lost with its worktrees (bf-1rk.3.19): the unfinished run is
# aborted and cleaned, and its unpublished work stays on its branch.
lost="$(feature 'Run of a lost city')" || exit 1
lost_tree="$(bf_worktree_run "$rig" "$BULLETFARM_WORKTREE_BASE" "$lost" main "$(git -C "$rig" rev-parse refs/remotes/origin/main^{commit})")" || exit 1
git -C "$lost_tree" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm 'lost work' || exit 1
rm -rf "$BULLETFARM_WORKTREE_BASE/$lost"
result="$(bf "$lost")" || exit 1
t_eq 'the lost run is aborted' aborted "$(field "$lost" '.metadata["bf.phase"]')"
t_eq 'its branch is reported, not a checkout that is gone' "0 bulletfarm/run-$lost" "$(jq -r '"\(.retainedWorktrees|length) \(.keptBranches[0])"' <<< "$result")"
t_eq 'with its work' 'lost work' "$(git -C "$rig" log -1 --format=%s "bulletfarm/run-$lost")"
qa="$(engine bd create 'Manual QA' --type convoy --metadata "{\"bf.rig\":\"demo\",\"bf.qa_source\":\"$other\",\"bf.qa_head\":\"sample\",\"bf.qa_state\":\"running\"}" --silent)" || exit 1
held="$(engine bd create 'Held QA worker' --metadata "{\"bf.run_id\":\"$qa\"}" --silent)" || exit 1
engine bd update "$held" --status deferred >/dev/null || exit 1
t_status 'abort a QA run independently' 0 bf "$qa"
t_eq 'QA state' aborted "$(field "$qa" '.metadata["bf.qa_state"]')"
t_eq 'QA worker closed' closed "$(field "$held" '.status')"
t_eq 'QA source preserved' open "$(field "$other" '.status')"
review="$(engine bd create 'Code Review intake' --status in_progress --metadata '{"bf.review_watch":"github/example/fixture/project","bf.order_name":"review-demo","bf.change_number":7,"bf.head_sha":"sample"}' --silent)" || exit 1
cooked="$(engine formula cook bulletfarm-review --attach "$review" --var "review_bead=$review" --var rig=demo --var "workspace=$T_SCRATCH/review" --var "gate=$gate" --json)" || exit 1
review_root="$(jq -er '.root_id' <<< "$cooked")" || exit 1
triage="$(jq -er '.id_mapping["bulletfarm-review.triage.iteration.1"]' <<< "$cooked")" || exit 1
engine bd update "$triage" --status deferred >/dev/null || exit 1
t_status 'abort Code Review by its workflow ID' 0 bf "$review_root"
t_eq 'review verdict recorded' cancel "$(field "$review" '.metadata["bf.review_outcome"]')"
t_eq 'held reviewer closed' closed "$(field "$triage" '.status')"
t_eq 'unrelated feature survives Code Review abort' open "$(field "$other" '.status')"
engine bd close "$other" >/dev/null || exit 1
t_status 'natural completion cannot be overwritten' 1 bf "$other"
t_done
