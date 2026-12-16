# A review step that cannot be done ends its Code Review: native gc skips what
# is left, so no session starts for it. Real formulas, gate and control
# processing in a private city; no agent and no supervisor runs.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then t_done; fi
t_scratch
city="$T_SCRATCH/city"; rig="$T_SCRATCH/rig"; export GC_HOME="$T_SCRATCH/gc-home"
mkdir -p "$GC_HOME"; git init -qb main "$rig" || exit 1
"$T_ROOT/city/create.sh" --city "$city" --rig-name demo --rig-path "$rig" > "$T_SCRATCH/create.log" 2>&1 || { cat "$T_SCRATCH/create.log"; exit 1; }
trap 'gc stop "$city" >/dev/null 2>&1 || true; t_cleanup' EXIT
t_build_control_center || exit 1
engine() { gc --city "$city" --rig demo "$@" 2>/dev/null; }
settle() { engine convoy control "$1" >/dev/null; }
head=1111111111111111111111111111111111111111
mkdir -p "$city/.gc/bulletfarm/review-gates"
gate="$city/.gc/bulletfarm/review-gates/demo.sh"
printf '#!/bin/sh\nexec ruby --disable-gems "%s" "%s" demo\n' "$T_ROOT/commands/review-sweep/check.rb" "$city" > "$gate"; chmod +x "$gate"
# start NUMBER — sets $review, $work, $cooked.
start() {
  review="$(engine bd create "Code Review example/widgets #$1" --status in_progress --silent --metadata \
    "{\"bf.review_watch\":\"github/github.com/example/widgets\",\"bf.order_name\":\"review-widgets\",\"bf.forge\":\"github\",\"bf.host\":\"github.com\",\"bf.repository\":\"example/widgets\",\"bf.change_number\":$1,\"bf.head_sha\":\"$head\",\"bf.mode\":\"report\"}")" || exit 1
  work="$city/.gc/bulletfarm/reviews/demo/$review"; mkdir -p "$work/findings"
  cooked="$(engine formula cook bulletfarm-review --attach "$review" --var "review_bead=$review" --var rig=demo --var "workspace=$work" --var "gate=$gate" --json)" || exit 1
}
step() { jq -er --arg s "bulletfarm-review.$1" '.id_mapping[$s]' <<< "$cooked"; }
receipt() { jq -n --arg r "$2" --arg id "$review" --arg h "$head" "{receipt:\$r,review_id:\$id,head_sha:\$h} + $3" > "$work/$1"; }
state() { engine bd show "$1" --json | jq -r '.[0]|"\(.status)/\(.metadata["gc.outcome"] // "-")"'; }
# What a reviewer session could claim: ready work routed to a Bullet Farm agent.
claimable() { engine bd ready --limit 0 --json | jq '[.[]|select((.metadata["gc.routed_to"] // "")|startswith("demo/bulletfarm."))]|length'; }
shown() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo show "$review" 2>/dev/null; }
triaged='{status:"done",risk:"ordinary",tier:"standard",contracts:[],lanes:[{lane:"correctness",reason:"Behavior changed."},{lane:"docs",reason:"The guide changed."},{lane:"tests",reason:"Tests changed."}]}'

start 7
t_eq 'only triage can be claimed' 1 "$(claimable)"
receipt triage.json bulletfarm/review-triage/v2 '{status:"blocked",blocked_reason:"No confirmed profile."}'
engine bd close "$(step triage.iteration.1)" >/dev/null; settle "$(step triage)"
t_eq 'a blocked triage leaves nothing to claim' 0 "$(claimable)"
t_eq 'the final review is skipped' closed/skipped "$(state "$(step final.iteration.1)")"
t_eq 'publication is skipped' closed/skipped "$(state "$(step publish.iteration.1)")"
settle "$(step workflow-finalize)"
t_eq 'the workflow ends failed' closed/fail "$(state "$(jq -r .root_id <<< "$cooked")")"
out="$(shown)"
t_contains 'show says the review failed, with no sweep' '[Failed]' "$out"
t_contains 'show says why' 'Triage is blocked: No confirmed profile.' "$out"

start 8
receipt triage.json bulletfarm/review-triage/v2 "$triaged"
engine bd close "$(step triage.iteration.1)" >/dev/null; settle "$(step triage)"; settle "$(step triage-scope-check)"
lanes="$(engine bd show "$review" --json | jq -r '.[0].metadata["bf.lane_workflow_id"]')"
lane() { engine bd list --all --include-ephemeral --limit 0 --metadata-field "gc.root_bead_id=$lanes" --json | jq -er --arg s "$1" '.[]|select((.metadata["gc.step_ref"] // "")==$s)|.id'; }
t_eq 'the three lanes can be claimed, the final review cannot' 3 "$(claimable)"
engine bd update "$(lane docs.iteration.1)" --status in_progress --assignee session-docs >/dev/null
receipt findings/correctness.json bulletfarm/review-findings/v1 '{lane:"correctness",status:"blocked",blocked_reason:"The submodule is missing."}'
engine bd close "$(lane correctness.iteration.1)" >/dev/null; settle "$(lane bulletfarm-review-lanes.correctness)"
t_eq 'a blocked lane leaves nothing to claim' 0 "$(claimable)"
t_eq 'the lane no session started is skipped' closed/skipped "$(state "$(lane tests.iteration.1)")"
t_contains 'the review has failed as soon as the gate refused' 'The correctness lane is blocked: The submodule is missing.' "$(shown)"
settle "$(step final)"; settle "$(step workflow-finalize)"
settle "$(lane bulletfarm-review-lanes.correctness-scope-check)"; settle "$(lane bulletfarm-review-lanes.workflow-finalize)"
t_eq 'nothing became claimable when the workflows ended' 0 "$(claimable)"
t_eq 'the review workflow ends failed' closed/fail "$(state "$(jq -r .root_id <<< "$cooked")")"
t_eq 'the lanes workflow ends failed' closed/fail "$(state "$lanes")"

start 9
receipt triage.json bulletfarm/review-triage/v2 '{status:"done",risk:"trivial",tier:"cheap",contracts:[],lanes:[{lane:"docs",reason:"The guide changed."}]}'
engine bd close "$(step triage.iteration.1)" >/dev/null; settle "$(step triage)"; settle "$(step triage-scope-check)"
lanes="$(engine bd show "$review" --json | jq -r '.[0].metadata["bf.lane_workflow_id"]')"
receipt findings/docs.json bulletfarm/review-findings/v1 '{lane:"docs",status:"done",findings:[]}'
engine bd close "$(lane docs.iteration.1)" >/dev/null
out="$(shown)"
t_contains 'a lane whose gate has not run yet is shown as running' 'docs  attempt 1  Running' "$out"
t_not_contains 'and asks nobody for a decision' 'Gate decision' "$out"
settle "$(lane bulletfarm-review-lanes.docs)"; settle "$(lane bulletfarm-review-lanes.docs-scope-check)"; settle "$(lane bulletfarm-review-lanes.workflow-finalize)"
t_eq 'passed lanes end their workflow passed' closed/pass "$(state "$lanes")"
t_eq 'the final review can be claimed' 1 "$(claimable)"
receipt final.json bulletfarm/review-final/v1 '{status:"blocked",blocked_reason:"The discussions cannot be read."}'
engine bd close "$(step final.iteration.1)" >/dev/null; settle "$(step final)"
t_eq 'a blocked final review leaves nothing to claim' 0 "$(claimable)"
settle "$(step workflow-finalize)"
t_eq 'the workflow of a blocked final review ends failed' closed/fail "$(state "$(jq -r .root_id <<< "$cooked")")"
t_contains 'show names the final review' 'The final review is blocked: The discussions cannot be read.' "$(shown)"
t_done
