#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "$0")" && pwd -P)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/run-inspect.sh"
bf_cli_parse "$@" || exit 2
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
run=
options=()
for arg in "$@"; do
  case "$arg" in
    --progress-only) options=(--progress-only) ;;
    *) [ -z "$run" ] && [[ "$arg" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { cat "$dir/help.md" >&2; exit 2; }; run="$arg" ;;
  esac
done
[ -n "$run" ] || { cat "$dir/help.md" >&2; exit 2; }
result="$(bf_run_inspect ${options[@]+"${options[@]}"} "$run")"
# A published feature also shows the project's CI results for that revision,
# read from the forge now. A failure to read them never hides the run.
if [ "${#options[@]}" = 0 ] && jq -e '.run.kind == "feature" and .run.status == "closed" and (.proposalUrl // "") != "" and (.publishedHead // "") != ""' <<< "$result" >/dev/null; then
  checks="$("$BASH" "$dir/../checks/run.sh" --json "$run" 2>/dev/null)" && jq -e '.checksState' <<< "$checks" >/dev/null 2>&1 ||
    checks='{"checksState":"unknown","checks":[],"unavailable":{"kind":"error","message":"The checks could not be read; bulletfarm checks RUN says why."}}'
  # And where it stands against its target branch, fetched now.
  branch="$("$BASH" "$dir/../update/run.sh" --check --json "$run" 2>/dev/null)" && jq -e '.changeState' <<< "$branch" >/dev/null 2>&1 ||
    branch="$(jq -nc --arg run "$run" '{runId: $run, behindUnknown: "it could not be read; bulletfarm update \($run) --check says why"}')"
  result="$(jq -c --argjson checks "$checks" --argjson branch "$branch" '.checks = $checks | .branch = $branch' <<< "$result")"
fi
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else
  # The state in the header, the flow and the approval mode are the panel's
  # words (lib/panel-words.jq); a direct run has no design approval.
  jq -r -L "$dir/../../lib" 'include "panel-words";
    "\(.run.id)  \(.run.title)  [\(rw_phase(.run; .) | rw_word)\(if .checks.checksState | IN("failed", "running", "unknown") then ", \(.checks.checksState | rw_checks_word | ascii_downcase)" else "" end)]",
    (if .flow then "Flow: \(.flow | rw_flow_word)\(if .run.lightRework then ", light rework by Solo" else "" end)" else empty end),
    (if .mode and .flow == "full" then "Design approval: \(.mode | rw_mode_word)" else empty end),
    (if (.stages // []) | length > 0 then "Stages: " + ([.stages[] | .label + " " +
      ({done: "✓", current: "▶ now", waiting: "◆ you", blocked: "✗ blocked", failed: "✗ failed", pending: "·", skipped: "– skipped"}[.state] // .state) +
      (if .detail then " (\(.detail))" else "" end)] | join(" › ")) else empty end),
    (if .nextAction then "Current step: \(.nextAction.currentStep)", "Next action: \(.nextAction.state)",
      "Waiting for: \(.nextAction.waitingFor)", "Can advance: \(.nextAction.advanceBy)",
      (if .nextAction.holder then "Held by: \(.nextAction.holder)" else empty end),
      (.nextAction.failure // empty | "Failed step: \(.step)\(if .unit then " (unit \(.unit))" else "" end), attempt \(.attempts)\(if .maxAttempts then " of \(.maxAttempts)" else "" end)\(if .gateId then ", gate \(.gateId)" else "" end)"),
      (.run.id as $id | .nextAction.resume // empty | "Resume: bulletfarm resume \($id)  (\(.resumeStep); \(if .spendsTokens then "spends tokens" else "no tokens" end)) \(.summary)"),
      (.run.id as $id | .nextAction.pendingGate // empty | "Gate decision: the \(.step) gate\(if .unit then " for unit \(.unit)" else "" end) stopped at attempt \(.attempt); bulletfarm retry-gate \($id) \(.controlId), or bulletfarm skip-gate \($id) \(.controlId) --reason TEXT"),
      (if .nextAction.lastTransition then "Last transition: \(.nextAction.lastTransition)" else empty end),
      (if .nextAction.lastTransitionAt then "Last transition at: \(.nextAction.lastTransitionAt)" else empty end) else empty end),
    (if .tokens == null then "Tokens: unrecorded" elif .cacheReadTokens == null then "Tokens: \(.tokens)"
      else "Tokens: \(.tokens - .cacheReadTokens) new, \(.cacheReadTokens) cache reads" end), (.proposalUrl // empty),
    (.checks // empty | rw_checks_lines),
    (if .checks.checksState == "failed" then "Rework: bulletfarm rework \(.run.id) --note TEXT --failing-checks  (spends tokens)" else empty end),
    (.branch // empty | rw_branch_lines),
    (if .qa.qaRunId then "AI Manual QA: \(.qa.qaRunId)  \(.qa.state | rw_qa_word)", "Source feature: \(.qa.sourceRunId)",
      "Source revision: \(.qa.headSha)", (.qa.summary // empty), (.qa.blockedReason // empty),
      (.qa.plan[]? | "Plan  \(.id)  \(.driver)  \(.criterion)\n  \(.action) — \(.expected)"),
      (.qa.criteria[]? | "Result  [\(.result)] \(.criterion)\n  \(.action) — \(.evidence)") else empty end),
    (if .review.orderName then "Code Review: \(.review.orderName)  \(if .review.verdict then (.review.verdict | rw_verdict_word) else (rw_phase(.run; .) | rw_word) end)",
      "Target: \(.review.changeUrl // .run.source)", "Reviewed revision: \(.review.headSha)",
      (if .review.coverage == "changes" then "Covers: the changes since \(.review.previousHeadSha[0:12]), reviewed by \(.review.previousRunId)"
        elif .review.coverageReason then "Covers: the whole change (\(.review.coverageReason))" else empty end),
      "Review lanes: \(.review.lanes | join(", "))",
      (.review.failureReason // empty | "Failure: \(.)"),
      (if .review.posted != null then "Posted: \(.review.posted)" else empty end),
      (.review.findings[]? | "Finding  \(.severity)/\(.confidence)\({new: "  New", open: "  Still open", resolved: "  Resolved by a person"}[.followUp // ""] // "")  \(.path):\(.line)  \(.claim)\(if .impact then "\n  Impact: \(.impact)" else "" end)\n  Evidence: \(.evidence)\n  Suggested fix: \(.suggestedFix)"),
      (.review | select(.featureRunId and (.findings | length > 0)) | if .featurePublishedHead == .headSha
        then "Rework: bulletfarm review-fixes \(.featureRunId)  lists these findings to choose from, posted or not"
        else "Rework: run \(.featureRunId) has published another revision since; review the change again to send findings" end),
      (.review.fixedFindings[]? | "Fixed  \(.severity)  \(.path):\(.line)  \(.claim)") else empty end),
    (.criteriaChanges[]? | "Changed criterion  \(.changed)  (rework \(.round))\n  Original: \(.original)"),
    (.verification // empty | "Verification on \(.head[0:12]):",
      (.commands[] | "Check  \(.checkResult)  \(.name)\(if .advisory then " (advisory)" else "" end)  \(.command)\(if .checkResult == "failed" and .exitCode != null then "  (exit \(.exitCode))" else "" end)",
        (if .verifies then "  Verifies: \(.verifies)" else empty end), (if .reason then "  \(.reason)" else empty end)),
      (.commands[] | select(.final and .checkResult != "passed") | "Left to Manual QA: \(.name)\(if .verifies then " — \(.verifies)" else "" end)"),
      (if .criteria then (.criteria[] | "Criterion  \(.criterionState | rw_criterion_word)  \(.criterion)\(if .unit then "  (unit \(.unit))" else "" end)",
          (.verifiedBy[]? | "  By: \(.command)\(if (.tests // []) | length > 0 then " (\(.tests | join(", ")))" else "" end) — \(.role | rw_criterion_role)"),
          (if .reason then "  \(.reason)" else empty end))
       else "Acceptance criteria: what verified each one was not recorded",
         (.manualQa[] | "Left to Manual QA: \(.criterion)\(if .reason != "" then " (\(.reason))" else "" end)") end)),
    (if .design then "\nDesign\n\(.design)" else empty end),
    (.units[] | "Unit  \(.id)  \(.status | rw_unit_word)  \(.title)",
      (if .implementationRole then "  Specialist: \(.implementationRole)  Tester: \(if .tester then "assigned" else "omitted" end)" else empty end)),
    (.gates[]? | "Gate  \(.unit // "") \(.step)  attempt \(.attempt)  \(rw_gate_word)",
       (if .controlId then "Gate control: \(.controlId)" else empty end),
       (if .operator then "Operator: \(.operator)  \(.operatorAction)  \(.operatorReason // "")" else empty end),
       (.stdout // empty), (.stderr // empty), (if .truncated then "[output truncated]" else empty end))' <<< "$result"
fi
