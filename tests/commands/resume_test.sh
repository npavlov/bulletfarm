# Contract: `bulletfarm resume RUN` continues a feature run from the step that
# failed. A publication that failed after the agent work passed its gate (a
# forge setting, a push origin refused for its credentials) runs the
# publication gate again on that verified revision, with no agent and no
# second draft; a moved run branch is refused. A step whose agent work did not
# pass starts that work again in a new workflow. A run dispatch did not start
# goes back to dispatch. gc is the fixture fake, the forge the recorded GitHub
# fake, the remote a local bare repository.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
rig="$S/rig"; city="$S/city"; base="$S/trees"; remote="$S/remote.git"; run=demo-run
# The operator's own git configuration (helpers, URL rewrites) stays out.
export GIT_CONFIG_GLOBAL="$S/global.gitconfig" GIT_CONFIG_NOSYSTEM=1
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST BULLETFARM_RIG BULLETFARM_RIG_DIR \
  GC_RIG GC_RIG_ROOT GC_BEAD_ID
export GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc" BF_FIXTURE_DB="$S/beads.json" BULLETFARM_WORKTREE_BASE="$base"
export BF_FORGE_RETRIES=0 BF_FORGE_SLEEP=true

mkdir -p "$S/bin" "$S/forge" "$S/responses"
cp -Rf "$T_ROOT/tests/fixtures/forge/github/." "$S/responses/"
cat > "$S/bin/gh" <<STUB
#!/bin/bash
export BF_FAKE_DIR="$S/responses" BF_FAKE_STATE="$S/forge"
exec "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "\$@"
STUB
chmod +x "$S/bin/gh"
export PATH="$S/bin:$PATH"

git init -q --bare "$remote" && git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name Fixture && git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/demo" "$rig/.bulletfarm" "$city/.gc/bulletfarm/profiles/demo"
echo 'A feature' > "$rig/specs/demo/source.md"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["src/**"]\n[commands]\ntest="echo ran >> %s/checks"\n' "$S" > "$rig/.bulletfarm/profile.toml"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
git -C "$rig" add . && git -C "$rig" commit -qm Seed || exit 1
git -C "$rig" remote add origin "$remote" && git -C "$rig" push -q origin main || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
conf="$city/.gc/bulletfarm.conf"
git config --file "$conf" rig.demo.forge github
git config --file "$conf" rig.demo.host fixture.invalid

tree="$(/bin/bash -c '. "$1/lib/worktree.sh"; bf_worktree_run "$2" "$3" "$4" main "$5"' _ "$T_ROOT" "$rig" "$base" "$run" "$start" 2>/dev/null)" || exit 1
mkdir -p "$tree/src" && echo 'value' > "$tree/src/value.txt"
git -C "$tree" add . && git -C "$tree" commit -qm Implement || exit 1
head="$(git -C "$tree" rev-parse HEAD)"
mkdir -p "$S/receipts"
receipt="$S/receipts/demo-solo.json"
jq -n --arg tree "$tree" --arg head "$head" '{worktree: $tree, branch: "bulletfarm/run-demo-run",
  commits: [{sha: $head}], summary: "Implemented.", acceptance: [{criterion: "Value exists", evidence: "src/value.txt"}]}' > "$receipt"

bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo "$@"; }
meta() { jq -r --arg id "$1" --arg k "$2" '.[$id].metadata[$k] // empty' "$BF_FIXTURE_DB"; }
status() { jq -r --arg id "$1" '.[$id].status // empty' "$BF_FIXTURE_DB"; }
patch() { jq "$@" "$BF_FIXTURE_DB" > "$S/db" && mv -f "$S/db" "$BF_FIXTURE_DB"; }
drafts() { cat "$S/forge/calls" 2>/dev/null | awk '/POST repos\/example-org\/widgets\/pulls($| )/{n++} END {print n+0}'; }
# gc finishing a workflow whose STEP failed after its attempts: the logical
# control and the workflow root close with a failed outcome.
fail_step() {
  local root="$1" step="$2"
  patch --arg root "$root" --arg step "$step" '.[$root] += {status: "closed", metadata: ((.[$root].metadata // {}) + {"gc.kind": "workflow", "gc.outcome": "fail"})} |
    .["\($root)-\($step)"] = {id: "\($root)-\($step)", status: "closed", closed_at: "2026-12-08T10:00:00Z",
      metadata: {"gc.kind": "ralph", "gc.root_bead_id": $root, "gc.step_id": $step, "gc.outcome": "fail", "gc.max_attempts": "3"}}'
}

# --- A direct run whose publication failed on a forge setting.
jq -n --arg start "$start" '{
  "demo-run": {id: "demo-run", title: "Feature: demo", status: "open", issue_type: "convoy", metadata: {
    "bf.flow": "direct", "bf.rig": "demo", "bf.mode": "manual", "bf.phase": "implementing", "bf.spec_dir": "specs/demo",
    "bf.target": "main", "bf.start_commit": $start, "bf.implementation_base": $start, "bf.tester": "false", "bf.plan_generation": "0",
    "bf.build_workflow": "demo-direct-flow"}},
  "demo-direct-flow": {id: "demo-direct-flow", status: "open", metadata: {"gc.kind": "workflow", "gc.formula_name": "bulletfarm-direct"}},
  "demo-solo": {id: "demo-solo", status: "closed", metadata: {"bf.run_id": "demo-run", "bf.role": "solo", "gc.attempt": "1",
    "gc.root_bead_id": "demo-direct-flow", "gc.logical_bead_id": "demo-solo-step"}},
  "demo-solo-step": {id: "demo-solo-step", status: "open", metadata: {"gc.kind": "ralph", "gc.max_attempts": "3", "gc.control_epoch": "2"}}}' > "$BF_FIXTURE_DB"
t_status 'nothing failed yet: nothing to resume' 1 bf resume "$run" --json
t_contains 'says why' 'nothing to resume' "$T_OUT"

t_status 'the publication gate halts on the missing repository' 1 env GC_BEAD_ID=demo-solo \
  ruby --disable-gems "$T_ROOT/lib/pipeline-final.rb" "$city" demo "$rig" "$base" "$run" solo "$receipt"
t_contains 'the halted gate names resume' "bulletfarm resume $run" "$T_OUT"
t_eq 'the halted step gets no further attempt' 1/3 "$(meta demo-solo-step gc.max_attempts)/$(meta demo-solo-step gc.control_epoch)"
t_eq 'the gate recorded the verified revision' "$head" "$(meta demo-run bf.verified_head)"
t_eq 'and the draft it would publish' "$S/receipts/direct-draft.md" "$(meta demo-run bf.publish_body)"
fail_step demo-direct-flow solo

# The operator moved the branch after the failure: that revision is unverified.
echo 'unverified' > "$tree/src/extra.txt"
git -C "$tree" add . && git -C "$tree" commit -qm 'Unverified change' || exit 1
t_status 'a moved run branch is refused' 1 bf resume "$run" --json
t_contains 'names the verified revision to restore' "moved from its verified revision $head" "$T_OUT"
t_eq 'no workflow was started' demo-direct-flow "$(meta demo-run bf.build_workflow)"
t_eq 'a refusal records no round' '' "$(status demo-run-resume-1)"
git -C "$tree" reset -q --hard "$head" || exit 1

t_status 'resume after the failed publication' 0 bf resume "$run" --json
t_eq 'publication only, without tokens' publish/solo/false "$(jq -r '"\(.resumed)/\(.resumed_step)/\(.spends_tokens)"' <<< "$T_OUT")"
new="$(meta demo-run bf.build_workflow)"
t_eq 'a new publication workflow is current' bulletfarm-publish "$(meta "$new" gc.formula_name)"
t_eq 'attached to the round record' demo-run-resume-1 "$(meta "$new" gc.input_convoy_id)"
t_eq 'the round is recorded' publish/solo/demo-direct-flow "$(meta demo-run-resume-1 bf.resume_action)/$(meta demo-run-resume-1 bf.resume_step)/$(meta demo-run-resume-1 bf.resume_from)"
t_eq 'the parked step is closed so Gas City runs the gate' closed "$(status "$new-publish")"
t_eq 'nothing was pushed by resume itself' 0 "$(drafts)"
t_eq 'resume ran no checks' no "$([ -e "$S/checks" ] && echo yes || echo no)"

# The setting is still missing: the publication gate halts again, unpublished.
gate() { env GC_BEAD_ID="$new-publish" /bin/bash "$T_ROOT/lib/final-gate.sh" verify "$city" demo "$rig" "$base" "$run" publisher; }
t_status 'publication gate halts again while the setting is missing' 1 gate
t_eq 'still no draft' 0 "$(drafts)"
patch --arg id "$new-publish" '.[$id].metadata |= del(.["gc.outcome"], .["gc.failure_class"], .["bf.gate_halted"])'

git config --file "$conf" rig.demo.repository example-org/widgets

# With the setting fixed, origin refuses the push's credentials, as the forge
# did under the gc supervisor: the gate, run as gc runs it (with its recorded
# evidence), halts the step; resume then publishes again without an agent.
mkdir -p "$S/exec"
cat > "$S/exec/git-remote-https" <<'EOF'
#!/bin/sh
echo 'remote: Invalid username or token. Password authentication is not supported for Git operations.' >&2
echo "fatal: Authentication failed for 'https://fixture.invalid/example-org/widgets.git/'" >&2
exit 128
EOF
chmod +x "$S/exec/git-remote-https"
git -C "$rig" config remote.origin.pushurl https://fixture.invalid/example-org/widgets.git
checked_gate() { GC_BEAD_ID="$new-publish" GIT_EXEC_PATH="$S/exec" /bin/bash "$T_ROOT/lib/final-gate.sh" check "$city" demo "$rig" "$base" "$run" publisher; }
t_status 'a refused push halts the step' 1 checked_gate
t_eq 'the gate evidence records exit 1' 1 "$(meta "$new-publish-gate" bf.gate_exit)"
t_contains 'the evidence names git authentication' "git push authentication: origin refused the rig's git credentials" "$(meta "$new-publish-gate" bf.gate_stderr)"
t_eq 'the attempt is a halted hard failure' hard/fail/true "$(meta "$new-publish" gc.failure_class)/$(meta "$new-publish" gc.outcome)/$(meta "$new-publish" bf.gate_halted)"
t_eq 'nothing pushed, no draft' no/0 "$(git -C "$remote" rev-parse -q --verify "refs/heads/bulletfarm/run-$run" >/dev/null && echo yes || echo no)/$(drafts)"
rm -f "$S/checks"
fail_step "$new" publish
t_status 'resume after the refused push' 0 bf resume "$run" --json
t_eq 'publication only again, without tokens' publish/publish/false "$(jq -r '"\(.resumed)/\(.resumed_step)/\(.spends_tokens)"' <<< "$T_OUT")"
new="$(meta demo-run bf.build_workflow)"
t_eq 'round 2 publishes' demo-run-resume-2-workflow "$new"
git -C "$rig" config --unset remote.origin.pushurl

t_status 'with the setting fixed the publication gate publishes' 0 gate
t_eq 'the checks that passed before the refused push do not run again' no "$([ -e "$S/checks" ] && echo yes || echo no)"
t_contains 'and the run says so' 'passed not run again: it passed on the same files at' "$(meta demo-run bf.verification | jq -r '.commands[] | "\(.result) \(.reason)"')"
t_contains 'naming the gate that ran them' 'in the gate of demo-run-resume-1-workflow-publish' "$(meta demo-run bf.verification | jq -r '.commands[].reason')"
t_eq 'the verified revision was pushed' "$head" "$(git -C "$remote" rev-parse "refs/heads/bulletfarm/run-$run")"
t_eq 'exactly one draft' 1 "$(drafts)"
t_eq 'run closed as a draft' closed/draft "$(status demo-run)/$(meta demo-run bf.phase)"
t_status 'a repeated gate run publishes nothing more' 0 gate
t_eq 'still exactly one draft' 1 "$(drafts)"
t_status 'a published run is not resumed' 1 bf resume "$run" --json
t_contains 'points at rework' 'rework' "$T_OUT"

# --- A direct run whose Solo did not pass: Solo works again, without questions.
patch '.["demo-run"].status = "open" | .["demo-run"].metadata += {"bf.phase": "implementing", "bf.verified_head": "", "bf.build_workflow": "demo-direct-2"} |
  .["demo-direct-2"] = {id: "demo-direct-2", metadata: {"gc.formula_name": "bulletfarm-direct"}}'
fail_step demo-direct-2 solo
t_status 'resume a failed Solo step' 0 bf resume "$run" --json
t_eq 'Solo again, spending tokens' solo/true "$(jq -r '"\(.resumed)/\(.spends_tokens)"' <<< "$T_OUT")"
t_eq 'a fresh direct assignment for round 3' demo-run-direct-resume-3-workflow "$(meta demo-run bf.build_workflow)"
t_eq 'no questions are asked again' assume "$(meta demo-run-direct-resume-3-workflow gc.var.questions)"

# --- Solo's gate halted on a missing program: its committed work goes to the
# gate first. The first try is cut off before it releases the gate.
new=demo-run-direct-resume-4-workflow
patch '.["demo-direct-5"] = {id: "demo-direct-5", metadata: {"gc.formula_name": "bulletfarm-direct"}} |
  .["demo-run"].metadata["bf.build_workflow"] = "demo-direct-5" |
  .["demo-direct-5-solo-1"] = {id: "demo-direct-5-solo-1", status: "closed", metadata: {"bf.run_id": "demo-run", "bf.role": "solo",
    "gc.root_bead_id": "demo-direct-5", "gc.step_id": "solo", "gc.attempt": "1", "bf.gate_halted": "true", "gc.failure_reason": "test needs demo-tool."}}'
fail_step demo-direct-5 solo
receipts="$city/.gc/bulletfarm/receipts/$run"; mkdir -p "$receipts"
jq '. + {status: "done", role: "solo", run_id: "demo-run", bead_id: "demo-direct-5-solo-1", attempt: 1}' "$receipt" > "$receipts/demo-direct-5-solo-1.json"
cat > "$S/cut" <<CUT
#!/bin/bash
case "\$*" in *'bd close '*-handoff*) echo cut >&2; exit 1 ;; esac
exec "$T_ROOT/tests/fixtures/pipeline/gc" "\$@"
CUT
chmod +x "$S/cut"
t_status 'the resume is cut off' 1 env GC_BIN="$S/cut" "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo resume "$run" --json
t_eq 'with its workflow current and nothing released' "$new/$new/open" "$(meta demo-run bf.build_workflow)/$(meta demo-run bf.resume_release)/$(status "$new-handoff")"
t_status 'resuming again finishes it' 0 bf resume "$run" --json
t_eq 'as a resume of Solo' solo/solo "$(jq -r '"\(.resumed)/\(.resumed_step)"' <<< "$T_OUT")"
t_contains 'whose gate comes first' 'Solo works only if the gate refuses' "$(jq -r .summary <<< "$T_OUT")"
t_eq 'no agent can claim the step' closed/closed "$(status "$new-handoff")/$(status "$new-solo-1")"
t_eq 'the gate reads the finished work' "$new-solo-1/1/$head" "$(jq -r '"\(.bead_id)/\(.attempt)/\(.commits[0].sha)"' "$receipts/$new-solo-1.json")"
t_eq 'in one round' "4/" "$(meta demo-run bf.resume_generation)/$(meta demo-run bf.resume_release)"
t_status 'repeating it finds nothing to do' 1 bf resume "$run" --json
t_eq 'and starts nothing' "" "$(status demo-run-resume-5)"

# Uncommitted changes are not finished work: Solo works again.
patch --arg id "$new-solo-1" '.[$id].metadata += {"gc.outcome": "fail"}'
fail_step "$new" solo
echo unfinished > "$tree/unfinished"
t_status 'resume with a changed worktree' 0 bf resume "$run" --json
t_eq 'gives the step to Solo' "" "$(status demo-run-direct-resume-5-workflow-handoff)"
rm -f "$tree/unfinished"

# --- A direct run whose test step failed after Solo passed: only the Tester.
patch '.["demo-run"].metadata += {"bf.tester": "true", "bf.phase": "testing", "bf.solo_head": "'"$head"'", "bf.build_workflow": "demo-direct-3"} |
  .["demo-direct-3"] = {id: "demo-direct-3", metadata: {"gc.formula_name": "bulletfarm-direct-tested"}}'
fail_step demo-direct-3 test
t_status 'resume a failed test step' 0 bf resume "$run" --json
t_eq 'the Tester again' test/test "$(jq -r '"\(.resumed)/\(.resumed_step)"' <<< "$T_OUT")"
t_eq 'a retest workflow is current' bulletfarm-retest "$(meta "$(meta demo-run bf.build_workflow)" gc.formula_name)"

# --- The operator corrected the run after the step failed: the work that has to
# follow the correction comes first. On a copy of the store, so no round counts.
cp -f "$BF_FIXTURE_DB" "$S/before-correction"
patch '.["demo-run"].metadata += {"bf.answers_revision": "1", "bf.build_workflow": "demo-direct-3"}'
t_status 'resume a failed test step after a correction' 0 bf resume "$run" --json
t_eq 'Solo first, then the Tester' solo/test "$(jq -r '"\(.resumed)/\(.resumed_step)"' <<< "$T_OUT")"
cp -f "$S/before-correction" "$BF_FIXTURE_DB"
patch '.["demo-run"].metadata += {"bf.answers_revision": "1", "bf.solo_answers_revision": "1", "bf.build_workflow": "demo-direct-3"}'
t_status 'resume when Solo already followed it' 0 bf resume "$run" --json
t_eq 'only the Tester' test/test "$(jq -r '"\(.resumed)/\(.resumed_step)"' <<< "$T_OUT")"
cp -f "$S/before-correction" "$BF_FIXTURE_DB"
patch '.["demo-run"].metadata += {"bf.flow": "full", "bf.phase": "reviewing", "bf.crew_policy": "specialists", "bf.plan_generation": "1", "bf.answers_revision": "1", "bf.review_workflow": "demo-review"} |
  .["demo-review"] = {id: "demo-review", metadata: {"gc.formula_name": "bulletfarm-design-review"}}'
fail_step demo-review review
t_status 'resume a failed review of a design corrected since' 0 bf resume "$run" --json
t_eq 'no review of the outdated design' replan/2 "$(jq -r '"\(.resumed)/\(.plan_generation)"' <<< "$T_OUT")"
cp -f "$S/before-correction" "$BF_FIXTURE_DB"

# --- A full run whose integrate step failed before its work was verified.
patch '.["demo-run"].metadata += {"bf.flow": "full", "bf.phase": "implementing", "bf.crew_policy": "specialists",
    "bf.crew_workflows": "[\"demo-lane\"]", "bf.unit_convoy": "demo-units", "bf.build_workflow": "demo-build", "bf.plan_generation": "1"} |
  .["demo-units"] = {id: "demo-units", issue_type: "convoy", status: "open", metadata: {}, dependencies: [{id: "demo-unit", dependency_type: "tracks"}]} |
  .["demo-unit"] = {id: "demo-unit", status: "open", metadata: {"bf.run_id": "demo-run", "bf.unit_id": "api", "bf.unit_paths": "[]", "bf.success_gate": "demo-pass"}} |
  .["demo-pass"] = {id: "demo-pass", status: "open", metadata: {"bf.run_id": "demo-run", "bf.success_for": "demo-unit"}} |
  .["demo-build"] = {id: "demo-build", metadata: {"gc.formula_name": "bulletfarm-integrate"}}'
fail_step demo-build integrate
t_status 'integration does not run again over a failed unit' 1 bf resume "$run" --json
t_contains 'says which work is missing' 'not every unit passed' "$T_OUT"
patch '.["demo-unit"].status = "closed" | .["demo-pass"].status = "closed"'
t_status 'resume a failed integration' 0 bf resume "$run" --json
t_eq 'the Integrator again' integrate/true "$(jq -r '"\(.resumed)/\(.spends_tokens)"' <<< "$T_OUT")"
reintegrate="$(meta demo-run bf.build_workflow)"
t_eq 'a reintegration workflow is current' bulletfarm-reintegrate "$(meta "$reintegrate" gc.formula_name)"
t_eq 'one round per resume; refusals record none' 7 "$(meta demo-run bf.resume_generation)"

# --- A full run whose planning failed: a new Architect revision.
patch '.["demo-run"].metadata += {"bf.phase": "planning", "bf.plan_workflow": "demo-plan"} |
  .["demo-plan"] = {id: "demo-plan", metadata: {"gc.formula_name": "bulletfarm-plan"}}'
fail_step demo-plan plan
t_status 'resume a failed planning step' 0 bf resume "$run" --json
t_eq 'a new design revision' replan/2/planning "$(jq -r '"\(.resumed)/\(.plan_generation)/\(.phase)"' <<< "$T_OUT")"
t_contains 'the Architect is told why' 'failed plan step' "$(meta demo-run-plan-2 bf.replan_note)"

# --- Refusals.
patch '.["demo-run"].metadata += {"bf.abort_requested": "true"}'
t_status 'an aborted run is not resumed' 1 bf resume "$run" --json
t_contains 'says it was aborted' 'aborted' "$T_OUT"
patch '.["demo-run"].metadata += {"bf.abort_requested": "", "bf.phase": "preparing", "bf.plan_workflow": "", "bf.build_workflow": ""}'
t_status 'a run dispatch did not start goes back to dispatch' 1 bf resume "$run" --json
t_contains 'dispatch --resume ran' 'dispatch:' "$T_OUT"
t_status 'one run is required' 2 bf resume --json
t_done
