# Contract: `bulletfarm resume RUN` continues a full run whose unit was blocked
# or failed. It keeps the design and the passed units and starts one workflow
# for the failed unit only; finished work goes to its gate before any agent.
# Repeating or interrupting it never starts a second round. gc is the fake.
. "$(dirname "$0")/../helpers.sh"
t_scratch
. "$T_ROOT/tests/fixtures/pipeline/units.sh"
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo "$@"; }
open_left() { jq -r '[.[] | select(.metadata["bf.resume_member"]=="demo-left")] | length' "$BF_FIXTURE_DB"; }
# gc ending the workflow ROOT of left at STEP, and the gate's record of it.
stop_left() {
  local root="$1" step="$2" reason="$3"
  patch --arg root "$root" --arg step "$step" '
    .[$root] = ((.[$root] // {id: $root, metadata: {}}) + {status: "closed"}) |
    .[$root].metadata += {"gc.kind": "workflow", "gc.outcome": "fail", "gc.drain_member_id": "demo-left"} |
    .["\($root)-\($step)"] = {id: "\($root)-\($step)", status: "closed",
      metadata: {"gc.kind": "ralph", "gc.root_bead_id": $root, "gc.step_id": $step, "gc.outcome": "fail"}} |
    .["\($root)-\($step)-1"] = {id: "\($root)-\($step)-1", status: "closed",
      metadata: {"gc.root_bead_id": $root, "gc.step_id": $step, "gc.attempt": "1"}}'
  ruby --disable-gems "$T_ROOT/lib/unit-failure.rb" "$city" demo "$run" demo-left "$reason"
}
# receipt ATTEMPT_BEAD STATUS ACCEPTANCE: the Tester's, for the unit's tip.
receipt() {
  jq -n --arg id "$1" --arg status "$2" --argjson acceptance "$3" --arg head "$(tip left)" \
    '{role: "tester", bead_id: $id, attempt: 1, status: $status, head_sha: $head, acceptance: $acceptance}' > "$S/receipts/$1.json"
}
answer() { jq -r '"\(.resumed)/\(.resumed_step)"' <<< "$T_OUT"; }

work left src/left.txt left && work right src/right.txt right || exit 1
verified left bf.hand_head && verified right bf.hand_head && pass right || exit 1

# --- The Tester was blocked: it works again, and nothing else does.
receipt wf-left-test-1 blocked '[]'
stop_left wf-left test 'No test data.' || exit 1
patch '.["wf-left"].status = "open"'
t_status 'a workflow gc is still closing' 1 bf resume "$run" --json
t_contains 'is named' 'still closing the failed workflow of unit left' "$T_OUT"
patch '.["wf-left"].status = "closed"'
t_status 'resume the blocked unit' 0 bf resume "$run" --json
t_eq 'at the step that stopped' 'unit/test for unit left' "$(answer)"
first=demo-left-resume-1-workflow
t_eq 'one workflow for that unit' "1/bulletfarm-unit-resume/demo-left" "$(open_left)/$(meta "$first" gc.formula_name)/$(meta "$first" gc.drain_member_id)"
t_eq 'the Tester claims its step' closed/open "$(status "$first-handoff")/$(status "$first-test-1")"
t_contains 'and reads why it stopped' 'No test data.' "$(meta demo-left bf.resume_note)"
t_eq 'the run goes on' 'implementing///' "$(meta demo-run bf.phase)/$(meta demo-run bf.blocked_unit)/$(meta demo-left bf.phase)/$(meta demo-total bf.phase)"
t_eq 'with its design, integration and passed unit' "demo-build/1/$(tip right)/closed" \
  "$(meta demo-run bf.build_workflow)/$(meta demo-run bf.plan_generation)/$(meta demo-right bf.hand_head)/$(status demo-right)"
t_status 'resuming it again finds nothing to do' 1 bf resume "$run" --json
t_eq 'and starts no second round' 1 "$(open_left)"

# --- The work was finished and its gate halted the step because the host lacks
# a program (lib/gate-halt.rb: attempt 1 of 3); the resume is cut off.
receipt "$first-test-1" done '[{"criterion": "Works", "result": "pass"}]'
stop_left "$first" test 'test needs demo-tool.' || exit 1
patch --arg id "$first-test-1" '.[$id].metadata += {"bf.gate_halted": "true", "gc.outcome": "fail", "gc.failure_class": "hard", "gc.failure_reason": "test needs demo-tool."}'
cat > "$S/cut" <<CUT
#!/bin/bash
case "\$*" in *'bd close '*-handoff*) echo cut >&2; exit 1 ;; esac
exec "$T_ROOT/tests/fixtures/pipeline/gc" "\$@"
CUT
chmod +x "$S/cut"
t_status 'an interrupted resume' 1 env GC_BIN="$S/cut" "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo resume "$run" --json
second=demo-left-resume-2-workflow
t_eq 'leaves the run blocked and the unit held' blocked/open "$(meta demo-run bf.phase)/$(status "$second-handoff")"
t_status 'is completed by the next one' 0 bf resume "$run" --json
t_eq 'in the same round' 2/implementing/closed "$(open_left)/$(meta demo-run bf.phase)/$(status "$second-handoff")"
t_contains 'which says why it stopped' 'test needs demo-tool.' "$(meta demo-left bf.resume_note)"
t_eq 'no agent claims the finished attempt' closed "$(status "$second-test-1")"
t_eq 'whose gate reads the receipt under its new bead' "$second-test-1/done/$(tip left)" \
  "$(jq -r '"\(.bead_id)/\(.status)/\(.head_sha)"' "$S/receipts/$second-test-1.json")"

# --- A test showed a defect: the Hand works again before the Tester.
receipt "$second-test-1" blocked '[{"criterion": "Works", "result": "fail"}]'
stop_left "$second" test 'The value is wrong.' || exit 1
t_status 'resume after a defect' 0 bf resume "$run" --json
t_eq 'at the implementation' 'unit/implement for unit left' "$(answer)"
third=demo-left-resume-3-workflow
t_eq 'then the Tester' open/open "$(status "$third-implement-1")/$(status "$third-test-1")"

# --- Units that total needs conflict: a person resolves it, then resumes.
work left src/right.txt left && verified left bf.tested_head && pass left >/dev/null 2>&1 || exit 1
t_eq 'the dependent stopped' blocked/total "$(meta demo-run bf.phase)/$(meta demo-run bf.blocked_unit)"
t_status 'an unresolved conflict is refused' 1 bf resume "$run" --json
t_contains 'with the path' src/right.txt "$T_OUT"
t_eq 'and stays with the person' blocked/open "$(meta demo-run bf.phase)/$(status demo-ready-total)"
echo both > "$(tree total)/src/right.txt"
git -C "$(tree total)" add . && git -C "$(tree total)" commit -qm 'Resolve' || exit 1
t_status 'after the resolution' 0 bf resume "$run" --json
t_eq 'the dependent starts from it' "closed/implementing/$(tip total)" \
  "$(status demo-ready-total)/$(meta demo-run bf.phase)/$(meta demo-total bf.base_commit)"
t_done
