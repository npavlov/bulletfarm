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
# One agent on a full run's branch: Solo, with no Architect, review or units.
verified() {
  jq --arg v '{"criteria":[{"criterion":"Read a value","unit":"io","state":"verified"}]}' '."demo-run".metadata["bf.verification"] = $v' \
    "$BF_FIXTURE_DB" > "$T_SCRATCH/db" && mv -f "$T_SCRATCH/db" "$BF_FIXTURE_DB"
}
run_meta() { jq -r --arg k "$1" '."demo-run".metadata[$k] // empty' "$BF_FIXTURE_DB"; }
reset_source full
t_status 'one agent and design units exclude each other' 2 act --note 'Fix' --light --unit io
t_status 'a full run goes to one agent' 0 act --note 'Fix the empty case' --light
t_eq 'at once, with the design it has' 'implementing/1' "$(jq -r '.phase+"/"+(.plan_generation|tostring)' <<< "$T_OUT")"
t_eq 'in the workflow of a direct run without a Tester' bulletfarm-direct "$(jq -r '."demo-workflow".metadata["gc.formula_name"]' "$BF_FIXTURE_DB")"
t_eq 'the run says so' true "$(run_meta bf.rework_light)"
t_eq 'the approved design stays recorded' "$digest" "$(run_meta bf.design_sha256)"
t_status 'no Architect works' 1 jq -e '."demo-run-plan-2"' "$BF_FIXTURE_DB"
t_status 'the same request again resumes it' 0 act --note 'Fix the empty case' --light
t_status 'the full round is another request' 1 act --note 'Fix the empty case'
reset_source direct
t_status 'a direct run accepts it' 0 act --note 'Fix direct' --light
t_eq 'and keeps its Tester' bulletfarm-direct-tested "$(jq -r '."demo-workflow".metadata["gc.formula_name"]' "$BF_FIXTURE_DB")"

# A note that changes an acceptance criterion.
reset_source full
t_status 'a run without recorded criteria has none to change' 1 act --note 'Fix' --light --criterion 'Read a value' --becomes 'Read two values'
verified
t_status 'an unknown criterion is refused' 1 act --note 'Fix' --light --criterion 'Write a value' --becomes 'Read two values'
t_contains 'naming it' 'no acceptance criterion "Write a value"' "$T_OUT"
t_status 'so is one that reads the same' 1 act --note 'Fix' --light --criterion 'Read a value' --becomes 'Read  a value'
t_status 'a criterion needs its new text' 2 act --note 'Fix' --light --criterion 'Read a value'
t_eq 'the run is still finished' closed "$(jq -r '."demo-run".status' "$BF_FIXTURE_DB")"
t_status 'a changed criterion is recorded' 0 act --note 'Read both' --light --criterion 'Read a value' --becomes 'Read two values'
t_eq 'with its original and round' 'Read a value > Read two values, 1' "$(run_meta bf.criteria_changes | jq -r '.[0] | "\(.original) > \(.changed), \(.round)"')"
tree="$base/demo-run/run"
t_eq 'and committed before the agent starts' "$(run_meta bf.criteria_commit)" "$(git -C "$tree" rev-parse HEAD)"
t_eq 'alone' specs/demo/criteria-changes.md "$(git -C "$tree" diff --name-only "$sha" HEAD)"
changes="$(cat "$tree/specs/demo/criteria-changes.md")"
t_contains 'the file has the original' '> Read a value' "$changes"
t_contains 'and the new text' '> Read two values' "$changes"
t_status 'the same request again changes nothing' 0 act --note 'Read both' --light --criterion 'Read a value' --becomes 'Read two values'
t_eq 'the change is recorded once' 1 "$(run_meta bf.criteria_changes | jq length)"
git -C "$tree" reset -q --hard "$sha"
reset_source full
echo 'local operator edits' > "$base/demo-run/run/uncommitted"
t_status 'operator edits preserved' 1 act --note 'Fix'
t_eq 'operator file remains' 'local operator edits' "$(cat "$base/demo-run/run/uncommitted")"
t_done
