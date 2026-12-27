# lib/panel-words.jq — the panel's vocabulary for the CLI, so `status`, `show` and
# `budget` name states with the same words as the panel
# (control-center/web/src/screens/runWords.ts: runPhase, phaseWords,
# waitingOwner, kindWords; vocabulary.ts: budgetWord; Budgets.tsx: labels).
# Change both together: tests/fixtures/panel-words/runs.json holds the runs and
# words both must give (tests/lib/panel_words_test.sh, runWords.test.ts).
#
#   jq -L "$PACK/lib" 'include "panel-words"; rw_phase(.; null) | rw_word'

def rw_key: (. // "") | gsub("^\\s+|\\s+$"; "") | ascii_downcase | gsub(" "; "_");

def rw_humanize:
  (. // "") | gsub("^\\s+|\\s+$"; "") | gsub("[_-]"; " ") | ascii_downcase
  | if . == "" then "" else (.[0:1] | ascii_upcase) + .[1:] end;

def rw_kinds: {feature: "Feature", qa: "AI Manual QA", review: "Code Review", legacy: "Legacy run"};
def rw_kind_word: rw_kinds[. // "legacy"] // rw_humanize;

def rw_words: {
  preparing: "Preparing", clarifying: "Clarifying", awaiting_answers: "Awaiting answers", planning: "Planning",
  design_review: "Design review", awaiting_approval: "Awaiting approval", approved: "Approved",
  implementing: "Implementing", testing: "Testing", integrating: "Integrating", updating: "Updating",
  gate_decision: "Gate decision", step_failed: "Step failed", blocked: "Blocked", queued: "Queued",
  qa_running: "Testing", reviewing_change: "Reviewing", harvested: "Harvested", finished: "Finished",
  aborted: "Aborted", failed: "Failed", cancelled: "Cancelled", skipped: "Skipped", open: "Open",
  unknown: "State not recorded",
  city_stopped: "City stopped", city_suspended: "City suspended", rig_suspended: "Rig suspended"
};
def rw_word: rw_words[.] // rw_humanize;
def rw_finished: IN("harvested", "finished", "aborted", "failed", "cancelled", "skipped");
def rw_needs_you: IN("awaiting_answers", "awaiting_approval", "gate_decision", "step_failed", "blocked",
  "city_stopped", "city_suspended", "rig_suspended");

def rw_feature_phase($closed):
  if . == "preparing" then "preparing"
  elif IN("awaiting_answers", "clarifying_questions") then "awaiting_answers"
  elif IN("planning", "replanning") then "planning"
  elif . == "reviewing" then "design_review"
  elif IN("awaiting_approval", "design_approval") then "awaiting_approval"
  elif IN("approved", "implementing", "testing", "integrating", "updating", "blocked", "failed", "skipped") then .
  elif . == "draft" then (if $closed then "harvested" else "integrating" end)
  elif IN("aborted", "run_aborted") then "aborted"
  elif IN("queuing", "queued") then "queued"
  elif . == "closed" then "harvested"
  elif IN("open", "in_progress") then "open"
  elif $closed then "finished"
  elif . != "" then "unknown"
  else "open" end;

# rw_pending_gate($run; $detail) — a stopped gate waits for the operator.
def rw_pending_gate($run; $detail):
  (($detail.nextAction // $run.nextAction) // {}) as $next
  | if ($detail.run.status == "closed") or ($run.status == "closed") then false
    else ((($detail.gates // []) | any(.controlId // "" | . != "")) or (($next.pendingGate.controlId // "") != "")) end;

# rw_phase($run; $detail) — where a run is; $detail is the run detail or null.
def rw_phase($run; $detail):
  ($run.kind // "legacy") as $kind
  | (($detail.nextAction // $run.nextAction) // {}) as $next
  | ($run.status == "closed") as $closed
  | ($next.currentStep | rw_key) as $step
  | if $step == "run_aborted" then "aborted"
    # The server reports a halt only on an open run that waits for Gas City or an agent.
    elif $next.halted != null and ($closed | not) then $next.halted.haltedBy
    elif $next.failure != null and ($closed | not) and ($step | startswith("blocked_unit") | not) then "step_failed"
    elif ($step | startswith("blocked_unit")) or ($next.state == "blocked" and ($closed | not) and $kind == "feature") then "blocked"
    elif ($closed | not) and rw_pending_gate($run; $detail) then "gate_decision"
    elif $kind == "qa" then
      ($detail.qa.state // ($step | sub("^manual_qa_"; ""))) as $state
      | if $state == "preparing" then "preparing"
        elif $state == "running" then "qa_running"
        elif $state == "done" then "finished"
        elif IN($state; "blocked", "aborted") then $state
        elif $closed then "finished"
        elif $run.status == "in_progress" then "qa_running"
        else "open" end
    elif $kind == "review" then
      ($step | sub("^code_review_"; "")) as $outcome
      | if $outcome == "pass" then "finished"
        elif $outcome == "cancel" then "cancelled"
        elif $outcome != "" and ($outcome | IN("workflow", "open", "in_progress", "closed") | not) then "failed"
        elif $closed then "finished"
        else "reviewing_change" end
    elif $kind == "feature" then
      first(($detail.phase, $run.phase | rw_key | select(. != "")), $step) as $raw
      | ($raw | rw_feature_phase($closed)) as $phase
      # The recorded phase moves on at dispatch, while the run's stages show the
      # Architect or Solo still deciding on clarifying questions.
      | (if ($closed | not) and ($phase | IN("open", "planning", "implementing"))
            and (($detail.stages // $run.stages // []) | any(.id == "questions" and .state == "current"))
         then "clarifying" else $phase end) as $phase
      | (if $closed and ($phase | rw_finished | not) then "finished" else $phase end) as $phase
      | if $phase == "finished" and ((($detail.proposalUrl // "") != "") or (($run.publishedHead // "") != "")) then "harvested" else $phase end
    elif $closed then "finished"
    elif $run.status == "blocked" then "blocked"
    else "open" end;

# A server sentence with bead ids and bookkeeping left out (cleanServerText).
def rw_clean: (. // "") | split(";") | map(gsub("^\\s+|\\s+$"; "")
    | select(. != "" and (test("^[a-z0-9]+(-[a-z0-9]+)+$"; "i") | not) and (test("Gas City confirms the transition"; "i") | not)))
  | join("; ");

# rw_waiting($run; $phase) — who acts next, as the panel's "Waiting for"
# (waitingOwner, and nextStep's advancedBy), from the recorded next action: a
# role is named at work only while a session holds the step, and then with what
# it works on: "Security is writing checkout-recovery".
def rw_waiting($run; $phase):
  ($run.nextAction // {}) as $next
  | ($next.waitingFor | rw_clean) as $waiting
  | (($next.advanceBy | rw_clean) | if . == "" then "Gas City" else . end) as $advance
  | (if $run.flow == "direct" then "Solo" else "Architect" end) as $asker
  | ($phase | IN("clarifying", "planning", "design_review", "implementing", "testing", "integrating", "updating")) as $agents
  | if $waiting != "" and ($agents or ($phase | IN("qa_running", "reviewing_change"))) and ($next.holder // "") != "" then $waiting
    elif $waiting != "" and $agents and $next.currentStep == "Unit dependencies" then $waiting
    else
  {awaiting_answers: "You: answer questions", awaiting_approval: "You: approve design",
     gate_decision: "You: gate decision", step_failed: "You: fix the failed step", blocked: "You: resolve the block",
     clarifying: "\($asker): clarifying questions", city_stopped: "You: start the city",
     city_suspended: "You: resume the city", rig_suspended: "You: resume the rig"}[$phase]
    // if ($phase | rw_finished) then "Nobody: finished"
       # A gate that waits out an outage of the forge or the bead store.
       elif $next.outage != null and ($next.holder // "") == "" then $advance
       elif $run.kind == "feature" and ($next.holder // "") == "" and $waiting != ""
         and $waiting != "Gas City to advance the recorded workflow"
         and ($phase | IN("planning", "design_review", "implementing", "testing", "integrating", "updating")) then $advance
       elif ($phase | IN("preparing", "queued")) then
         (if $next.resume != null then "Dispatch; if it stopped, you: resume the run or abort it" else "Gas City" end)
       else {planning: "Architect", design_review: "Design reviewer", approved: "Gas City",
             implementing: (if $run.flow == "direct" or $run.lightRework then "Solo" else "Hands" end), testing: "Tester",
             integrating: "Integrate gate", updating: (if $run.flow == "direct" then "Solo" else "Integrator" end), qa_running: "QA agent", reviewing_change: "Reviewers"}[$phase] // $advance end
    end;

def rw_flow_word: if . == "full" then "Full" elif . == "direct" then "Direct" else rw_humanize end;
def rw_mode_word: if . == "manual" then "Manual approval" elif . == "automatic" then "Automatic approval" else rw_humanize end;

def rw_unit_word:
  rw_key as $s
  | if IN($s; "closed", "passed", "done", "merged") then "Done"
    elif IN($s; "in_progress", "implementing", "running", "testing") then "In progress"
    elif IN($s; "open", "queued", "pending", "ready") then "Waiting"
    elif $s == "blocked" then "Blocked"
    elif IN($s; "failed", "gate_failed") then "Failed"
    elif $s == "skipped" then "Skipped"
    elif $s == "tombstone" then "Removed"
    else (rw_humanize | if . == "" then "Not recorded" else . end) end;

def rw_gate_word:
  if (.controlId // "") != "" then "Waiting for you"
  elif .outcome == "pass" then "Passed"
  elif .outcome == "fail" then "Failed"
  elif .outcome == "error" then "Could not run"
  elif .outcome == "timeout" then "Timed out"
  elif .outcome == "skipped" then "Skipped"
  elif (.outcome // "") == "" then (if .status == "closed" then "Closed" else "Running" end)
  else (.outcome | rw_humanize) end;

def rw_qa_word: {preparing: "Preparing", running: "Testing", done: "Done", blocked: "Blocked", aborted: "Aborted"}[.] // rw_humanize;

def rw_verdict_word:
  if IN("pass", "approve", "approved") then "Approved"
  elif . == "changes_requested" then "Changes requested"
  elif . == "comment" then "Comments only"
  else rw_humanize end;

# Budgets, as the panel's Guzzoline budgets name them.
def rw_budget_scope: if .scope == "run" and (.run // "") != "" then "Run \(.run)"
  else {run: "Each run", day: "Today (UTC)", witness: "Code Review today (UTC)"}[.scope] // (.scope | rw_humanize) end;
def rw_budget_word: {ok: "Within budget", warning: "Close to limit", exhausted: "Over budget", unlimited: "Unlimited"}[.] // (rw_humanize | if . == "" then "Unknown" else . end);

# vocabulary.ts: criterionStateWord, criterionRoleWord.
def rw_criterion_word: {verified: "Verified", manual_qa: "Left to Manual QA", not_recorded: "Not recorded"}[.] // rw_humanize;
def rw_criterion_role: if . == "implementer" then "Hand" else rw_humanize end;

# The published change's CI checks (changeChecks.ts: checksWord, checkWord, countsWord).
def rw_checks_word: {passed: "Checks passed", failed: "Checks failing", running: "Checks running", skipped: "Checks skipped",
  none: "No checks reported", unknown: "Checks unknown"}[.] // "Checks unknown";
def rw_checks_counts: . as $c | [("failed", "unknown", "running", "passed", "skipped") | select(($c[.] // 0) > 0) | "\($c[.]) \(.)"] | join(", ");
def rw_checks_lines:
  "\(.checksState | rw_checks_word)\(if .headSha then " on \(.headSha[0:12])" else "" end)\(.counts // {} | rw_checks_counts | if . == "" then "" else ": \(.)" end)",
  (if .unavailable then "  \(.unavailable.message)" else empty end),
  (if (.changeHeadSha // "") != "" and .changeHeadSha != .headSha then
    "  The change has moved to \(.changeHeadSha[0:12]); these are the published revision's checks." else empty end),
  (.checks[] | "CI  \(.changeCheckState)  \(.name)\(if .group then " (\(.group))" else "" end)\(if .required then "  required" elif .mayFail then "  allowed to fail" else "" end)",
    (if .detail then "  \(.detail)" else empty end), (if .url then "  \(.url)" else empty end));

# A finished run against its target branch (updateStatus.ts: positionWords, sameFilesWords).
# Nothing for a change that merged or closed, or a run that is open.
def rw_commits: "\(.) commit\(if . == 1 then "" else "s" end)";
def rw_same_files: if .sameFileCount == null then "Whether they change the run's files is unknown."
  elif .sameFileCount == 0 then "They change none of the run's files."
  else "They change \(.sameFileCount) of the run's files: \(.sameFiles | join(", "))\(if .sameFileCount > (.sameFiles | length) then " and \(.sameFileCount - (.sameFiles | length)) more" else "" end)." end;
def rw_branch_lines:
  if .behindUnknown then "Whether the target branch has moved is unknown: \(.behindUnknown)"
  elif (.behind // 0) > 0 then
    "\(.target) is \(.behind | rw_commits) ahead of this run. \(rw_same_files)",
    "  The verification belongs to the older base\(if .verifiedBase then " \(.verifiedBase[0:12])" else "" end), not to \(.target) as it is now.",
    (if .update.available then "Update: bulletfarm update \(.runId)  (spends tokens only on a conflict)" else "  No update: \(.update.reason // "no reason was given")" end)
  elif .behind == 0 then "Up to date with \(.target)"
  else empty end;
