. "$(dirname "$0")/../helpers.sh"
t_scratch
export BULLETFARM_CC_BIN="$T_SCRATCH/cc"
mkdir -p "$T_SCRATCH/city/.gc" "$T_SCRATCH/rig"
touch "$T_SCRATCH/city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$T_SCRATCH/rig" > "$T_SCRATCH/city/.gc/site.toml"
cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-run","title":"Inspect","status":"open","kind":"feature"},"units":[{"id":"api","title":"API","status":"in_progress"}],"flow":"full","mode":"automatic","tokens":1040,"cacheReadTokens":1000,"nextAction":{"state":"waiting","currentStep":"Design approval","waitingFor":"Operator approval","advanceBy":"Operator: approve the design","lastTransition":"Recorded state: awaiting_approval","lastTransitionAt":"2026-01-02T03:04:05Z"},"stages":[{"id":"questions","label":"Questions","state":"skipped","detail":"not requested"},{"id":"design","label":"Design","state":"done","detail":"revision 2"},{"id":"approval","label":"Approval","state":"waiting"},{"id":"implement","label":"Implement","state":"pending"}],"gates":[{"id":"gate-1","step":"verify","unit":"api","attempt":2,"status":"closed","outcome":"error","stderr":"runner unavailable","truncated":true}]}'
FAKE
chmod +x "$BULLETFARM_CC_BIN"
t_status 'show prints recorded dispatch settings' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-run
# The panel's words (bf-3qx.1.49): the header state, flow, approval mode, unit.
t_contains 'state in the header' 'demo-run  Inspect  [Awaiting approval]' "$T_OUT"
t_contains 'full flow' 'Flow: Full' "$T_OUT"
t_contains 'automatic approval' 'Design approval: Automatic approval' "$T_OUT"
t_contains 'unit status word' 'Unit  api  In progress  API' "$T_OUT"
t_contains 'lifecycle stages' 'Stages: Questions – skipped (not requested) › Design ✓ (revision 2) › Approval ◆ you › Implement ·' "$T_OUT"
t_contains 'new tokens apart from cache reads' 'Tokens: 40 new, 1000 cache reads' "$T_OUT"
t_contains 'current step' 'Current step: Design approval' "$T_OUT"
t_contains 'waiting reason' 'Waiting for: Operator approval' "$T_OUT"
t_contains 'last transition time' 'Last transition at: 2026-01-02T03:04:05Z' "$T_OUT"
t_contains 'gate could not run' 'attempt 2  Could not run' "$T_OUT"
t_contains 'gate output' 'runner unavailable' "$T_OUT"
t_contains 'trim marker' '[output truncated]' "$T_OUT"
t_not_contains 'no failure without one' 'Failed step' "$T_OUT"

cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-run","title":"Inspect","status":"open"},"units":[],"phase":"implementing","nextAction":{"state":"blocked","currentStep":"Integrate failed","waitingFor":"The integrate step failed after 3 of 3 attempts: final gate unavailable: forge repository not set","advanceBy":"Operator: read the gate error and fix its cause; no attempt remains, so abort the run and dispatch the spec again","failure":{"step":"integrate","attempts":3,"maxAttempts":3,"error":"final gate unavailable: forge repository not set","gateId":"it-3-gate"}},"stages":[{"id":"test","label":"Test","state":"done"},{"id":"integrate","label":"Integrate","state":"failed","detail":"integrate failed after 3 of 3 attempts: final gate unavailable: forge repository not set"},{"id":"draft","label":"Draft","state":"pending"}]}'
FAKE
t_status 'show reports a failed step' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-run
t_contains 'failed step in the header, not the stale phase' 'demo-run  Inspect  [Step failed]' "$T_OUT"
t_contains 'failed stage' 'Integrate ✗ failed (integrate failed after 3 of 3 attempts: final gate unavailable: forge repository not set)' "$T_OUT"
t_contains 'failed step' 'Current step: Integrate failed' "$T_OUT"
t_contains 'blocked state' 'Next action: blocked' "$T_OUT"
t_contains 'operator actions' 'Can advance: Operator: read the gate error' "$T_OUT"
t_contains 'failed step attempts' 'Failed step: integrate, attempt 3 of 3, gate it-3-gate' "$T_OUT"
t_not_contains 'no resume without an offer' 'Resume:' "$T_OUT"

cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-run","title":"Inspect","status":"open"},"units":[],"phase":"implementing","nextAction":{"state":"blocked","currentStep":"Integrate failed","waitingFor":"The integrate step failed","advanceBy":"Operator: read the gate error and fix its cause, then resume the run","failure":{"step":"integrate","attempts":1,"error":"forge configuration"},"resume":{"resumeStep":"publish","spendsTokens":false,"summary":"Resume runs the publication gate again on the verified run branch. No agent works."}}}'
FAKE
t_status 'show offers resume' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-run
t_contains 'resume line names the verb and its cost' 'Resume: bulletfarm resume demo-run  (publish; no tokens) Resume runs the publication gate again' "$T_OUT"

# A gate that stopped for the operator: the header, the advice and a line
# naming the commands that decide it, as the panel's Resolve gate does.
cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-run","title":"Inspect","status":"open"},"units":[],"phase":"implementing","nextAction":{"state":"waiting","currentStep":"Gate decision","waitingFor":"Operator decision on the test gate for unit search-index, which stopped at attempt 1","advanceBy":"Operator: retry or skip the gate; Gas City owns the next transition","pendingGate":{"id":"it-1","step":"test","unit":"search-index","attempt":1,"status":"closed","controlId":"it-1"}},"gates":[{"id":"it-1","step":"test","unit":"search-index","attempt":1,"status":"closed","controlId":"it-1"}]}'
FAKE
t_status 'show names a gate decision' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-run
t_contains 'gate decision in the header' 'demo-run  Inspect  [Gate decision]' "$T_OUT"
t_contains 'operator advances it' 'Can advance: Operator: retry or skip the gate' "$T_OUT"
t_contains 'gate decision commands' 'Gate decision: the test gate for unit search-index stopped at attempt 1; bulletfarm retry-gate demo-run it-1, or bulletfarm skip-gate demo-run it-1 --reason TEXT' "$T_OUT"

# A blocked unit with nothing to resume or retry is aborted, never reworked:
# rework reopens only a finished, published feature.
cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-run","title":"Inspect","status":"open"},"units":[],"phase":"blocked","nextAction":{"state":"blocked","currentStep":"Blocked unit theme-toggle","waitingFor":"Resolution of the blocked receipt or failed unit","advanceBy":"Operator: inspect the unit and gate evidence and resolve the cause; resume and rework cannot continue a blocked unit, so abort the run and dispatch the spec again"}}'
FAKE
t_status 'show advises a blocked run' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-run
t_contains 'blocked header' 'demo-run  Inspect  [Blocked]' "$T_OUT"
t_contains 'abort advice' 'Can advance: Operator: inspect the unit and gate evidence and resolve the cause; resume and rework cannot continue a blocked unit, so abort the run' "$T_OUT"
t_not_contains 'no resume offer' 'Resume:' "$T_OUT"
t_not_contains 'no gate decision' 'Gate decision:' "$T_OUT"

# A direct run has no design approval, whatever mode dispatch recorded.
cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-run","title":"Inspect","status":"open","kind":"feature"},"units":[],"flow":"direct","mode":"manual","phase":"implementing","nextAction":{"state":"working","currentStep":"Implementing","waitingFor":"Solo","advanceBy":"Solo"}}'
FAKE
t_status 'show a direct run' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-run
t_contains 'direct flow' 'Flow: Direct' "$T_OUT"
t_not_contains 'no design approval for direct flow' 'approval' "$T_OUT"
t_not_contains 'no dispatch mode' 'Dispatch mode' "$T_OUT"
t_contains 'implementing header' '[Implementing]' "$T_OUT"

# A light rework names its one agent, and a changed criterion keeps its original.
cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-run","title":"Inspect","status":"open","kind":"feature","lightRework":true},"units":[],"flow":"full","mode":"automatic","phase":"implementing","criteriaChanges":[{"original":"Read a value","changed":"Read two values","round":1}],"nextAction":{"state":"working","currentStep":"Implementing","waitingFor":"Solo","advanceBy":"Solo"}}'
FAKE
t_status 'show a light rework' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-run
t_contains 'its agent' 'light rework by Solo' "$T_OUT"
t_contains 'the changed criterion' 'Changed criterion  Read two values  (rework 1)' "$T_OUT"
t_contains 'and its original' 'Original: Read a value' "$T_OUT"

# A passed Code Review whose bead is still open reads as the panel's verdict.
cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-rv","title":"example/widgets #8","status":"open","kind":"review","source":"https://example.test/pull/8"},"units":[],"nextAction":{"state":"done","currentStep":"Code Review Pass"},"review":{"orderName":"review-widgets","verdict":"pass","headSha":"abc","coverage":"changes","previousRunId":"demo-r1","previousHeadSha":"0123456789abcdef","lanes":["general"],"findings":[{"path":"store","line":3,"side":"new","severity":"medium","confidence":"high","claim":"The guard is gone.","impact":"A row repeats.","evidence":"Line 3.","suggestedFix":"Restore it.","followUp":"open"}],"fixedFindings":[{"path":"limit","line":5,"side":"new","severity":"high","confidence":"high","claim":"The limit is ignored.","evidence":"Line 5.","suggestedFix":"Check it."}]}}'
FAKE
t_status 'show a passed review' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-rv
t_contains 'finished header' 'demo-rv  example/widgets #8  [Finished]' "$T_OUT"
t_contains 'verdict word' 'Code Review: review-widgets  Approved' "$T_OUT"
t_contains 'a finding that is still open' 'Finding  medium/high  Still open  store:3  The guard is gone.' "$T_OUT"
t_contains 'an earlier one that is fixed' 'Fixed  high  limit:5  The limit is ignored.' "$T_OUT"
t_contains 'what the review covers' 'Covers: the changes since 0123456789ab, reviewed by demo-r1' "$T_OUT"
t_contains 'a finding with its impact' '  Impact: A row repeats.' "$T_OUT"

# A failed one, as the control center derives it from the ended workflow.
cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-rf","title":"example/widgets #9","status":"in_progress","kind":"review","source":"https://example.test/pull/9"},"mode":"report","units":[],"nextAction":{"state":"blocked","currentStep":"Code Review Fail","waitingFor":"Nothing; the review failed. Triage is blocked: no confirmed profile","advanceBy":"Operator: fix the cause, then request the review again"},"review":{"orderName":"review-widgets","headSha":"abc","lanes":[],"findings":[],"failureReason":"Triage is blocked: no confirmed profile"}}'
FAKE
t_status 'show a failed review' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-rf
t_contains 'failed header' 'demo-rf  example/widgets #9  [Failed]' "$T_OUT"
t_contains 'why it failed' 'Failure: Triage is blocked: no confirmed profile' "$T_OUT"
t_not_contains 'a review has no design approval' 'Design approval' "$T_OUT"

# What the final gate verified: each command with its result, what a final
# check verifies, why one was skipped and what was left to Manual QA.
cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-run","title":"Inspect","status":"closed","kind":"feature"},"units":[],"flow":"direct","phase":"draft","verification":{"head":"0123456789abcdef0123","commands":[{"name":"test","command":"./scripts/check","final":false,"advisory":false,"checkResult":"passed","exitCode":0},{"name":"final_checks.integration","command":"./scripts/integration","final":true,"advisory":false,"verifies":"Database migrations","checkResult":"passed","exitCode":0},{"name":"final_checks.contract","command":"./scripts/contract","final":true,"advisory":true,"verifies":"The API contract","checkResult":"skipped","reason":"prerequisite ./ready failed (exit 1)"}],"manualQa":[{"criterion":"Export opens in a browser","reason":"needs a browser"}]}}'
FAKE
t_status 'show the verification' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-run
t_contains 'the revision' 'Verification on 0123456789ab:' "$T_OUT"
t_contains 'a project check' 'Check  passed  test  ./scripts/check' "$T_OUT"
t_contains 'a final check and what it verifies' 'Check  passed  final_checks.integration  ./scripts/integration
  Verifies: Database migrations' "$T_OUT"
t_contains 'a skipped advisory check and why' 'Check  skipped  final_checks.contract (advisory)  ./scripts/contract
  Verifies: The API contract
  prerequisite ./ready failed (exit 1)' "$T_OUT"
t_contains 'the skipped check is left to Manual QA' 'Left to Manual QA: final_checks.contract — The API contract' "$T_OUT"
t_contains 'and the Tester scenario' 'Left to Manual QA: Export opens in a browser (needs a browser)' "$T_OUT"
t_contains 'criteria without a record say so' 'Acceptance criteria: what verified each one was not recorded' "$T_OUT"

# Each acceptance criterion: what verified it, or why nothing did.
cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-run","title":"Inspect","status":"closed","kind":"feature"},"units":[],"flow":"full","phase":"draft","verification":{"head":"0123456789abcdef0123","commands":[{"name":"test","command":"./scripts/check","final":false,"advisory":false,"checkResult":"passed","exitCode":0}],"criteria":[{"criterion":"Totals are exported","unit":"api","criterionState":"verified","verifiedBy":[{"role":"tester","command":"test","tests":["TestTotals","TestEmpty"]},{"role":"implementer","command":"lint"}]},{"criterion":"Export opens in a browser","criterionState":"manual_qa","reason":"needs a browser"},{"criterion":"Old criterion","criterionState":"not_recorded"}],"manualQa":[{"criterion":"Export opens in a browser","reason":"needs a browser"}]}}'
FAKE
t_status 'show the criteria' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-run
t_contains 'a verified criterion names its commands, tests and role' 'Criterion  Verified  Totals are exported  (unit api)
  By: test (TestTotals, TestEmpty) — Tester
  By: lint — Hand' "$T_OUT"
t_contains 'one left to Manual QA says why' 'Criterion  Left to Manual QA  Export opens in a browser
  needs a browser' "$T_OUT"
t_contains 'one no receipt maps' 'Criterion  Not recorded  Old criterion' "$T_OUT"
t_not_contains 'nothing is listed twice' 'Left to Manual QA: Export' "$T_OUT"
t_done
