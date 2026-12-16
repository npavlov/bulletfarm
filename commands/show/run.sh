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
if [ "$BF_JSON" = 1 ]; then printf '%s\n' "$result"; else
  # The state in the header, the flow and the approval mode are the panel's
  # words (lib/panel-words.jq); a direct run has no design approval.
  jq -r -L "$dir/../../lib" 'include "panel-words";
    "\(.run.id)  \(.run.title)  [\(rw_phase(.run; .) | rw_word)]",
    (if .flow then "Flow: \(.flow | rw_flow_word)" else empty end),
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
    "Tokens: \(.tokens // "unrecorded")", (.proposalUrl // empty),
    (if .qa.qaRunId then "AI Manual QA: \(.qa.qaRunId)  \(.qa.state | rw_qa_word)", "Source feature: \(.qa.sourceRunId)",
      "Source revision: \(.qa.headSha)", (.qa.summary // empty), (.qa.blockedReason // empty),
      (.qa.plan[]? | "Plan  \(.id)  \(.driver)  \(.criterion)\n  \(.action) — \(.expected)"),
      (.qa.criteria[]? | "Result  [\(.result)] \(.criterion)\n  \(.action) — \(.evidence)") else empty end),
    (if .review.orderName then "Code Review: \(.review.orderName)  \(if .review.verdict then (.review.verdict | rw_verdict_word) else (rw_phase(.run; .) | rw_word) end)",
      "Target: \(.review.changeUrl // .run.source)", "Reviewed revision: \(.review.headSha)",
      "Review lanes: \(.review.lanes | join(", "))",
      (.review.failureReason // empty | "Failure: \(.)"),
      (if .review.posted != null then "Posted: \(.review.posted)" else empty end),
      (.review.findings[]? | "Finding  \(.severity)/\(.confidence)  \(.path):\(.line)  \(.claim)\n  Evidence: \(.evidence)\n  Suggested fix: \(.suggestedFix)") else empty end),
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
