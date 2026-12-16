. "$(dirname "$0")/../helpers.sh"
t_scratch
. "$T_ROOT/tests/fixtures/pipeline/rework-setup.sh"
act() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo rework demo-run "$@" --json; }
reset_source full
t_status 'blank note rejected before reopening' 1 act --note '   '
t_status 'unknown unit rejected' 1 act --note 'Fix' --unit unknown
t_eq 'unchanged convoy after rejected request' closed "$(jq -r '."demo-run".status' "$BF_FIXTURE_DB")"
t_status 'replan formerly cleaned full run from the published revision' 0 act --note 'Explain expected behavior'
t_eq 'replan submits fresh Architect generation' planning/2 "$(jq -r '.phase+"/"+(.plan_generation|tostring)' <<< "$T_OUT")"
t_eq 'new Architect receives note' 'Explain expected behavior' "$(jq -r '."demo-run-plan-2".metadata["bf.replan_note"]' "$BF_FIXTURE_DB")"
t_status 'unrelated overlapping rework rejected' 1 act --note 'Different'
reset_source direct
t_status 'direct flow has no selectable units' 1 act --note 'Fix direct' --unit io
t_status 'direct run reuses published branch and fresh Solo assignment' 0 act --note 'Fix direct'
t_status 'new direct assignment exists' 0 jq -e '."demo-run-direct-rw-1".metadata["bf.run_id"]=="demo-run"' "$BF_FIXTURE_DB"
t_status 'same direct request is idempotent' 0 act --note 'Fix direct'
t_eq 'run worktree still pins original commit' "$sha" "$(git -C "$base/demo-run/run" rev-parse HEAD)"
# The city that held the run's worktrees is gone; a new one reworks the run.
rm -rf "$base"; base="$T_SCRATCH/new-trees"; export BULLETFARM_WORKTREE_BASE="$base"
reset_source direct
t_status 'rework restores the checkout a lost city held' 0 act --note 'Fix direct'
t_eq 'at the published commit' "$sha" "$(git -C "$base/demo-run/run" rev-parse HEAD)"
reset_source full
echo 'local operator edits' > "$base/demo-run/run/uncommitted"
t_status 'operator edits preserved' 1 act --note 'Fix'
t_eq 'operator file remains' 'local operator edits' "$(cat "$base/demo-run/run/uncommitted")"
t_done
