. "$(dirname "$0")/../helpers.sh"
# `bulletfarm correct`: a correction of an answer, a fact or a changed spec file
# reaches the Architect before a review is spent on the outdated design. It is
# recorded beside the original answer, and whichever comes first, the
# correction or the end of a step, it is followed or refused, never lost.
t_scratch
rig="$T_SCRATCH/rig"; city="$T_SCRATCH/city"; base="$city/worktrees/demo"
tree="$base/demo-run/run"; spec="$tree/specs/export"; run=demo-run
receipts="$city/.gc/bulletfarm/receipts/$run"
mkdir -p "$rig/.bulletfarm" "$rig/specs/export" "$rig/export" "$city/.gc/bulletfarm/profiles/demo" "$receipts"
touch "$city/city.toml" "$rig/export/records"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
git init -q "$rig"
printf 'Export records as CSV with commas.\n' > "$rig/specs/export/spec.md"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["export/**"]\n[commands]\n' > "$rig/.bulletfarm/profile.toml"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
git -C "$rig" add . && git -C "$rig" -c user.name=Example -c user.email=fixture@example.invalid commit -qm Seed
git -C "$rig" worktree add -qb bulletfarm/run-demo-run "$tree"
seed="$(git -C "$tree" rev-parse HEAD)"
export BF_FIXTURE_DB="$T_SCRATCH/beads.json" GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc"
export BULLETFARM_CITY_DIR="$city" BULLETFARM_RIG_DIR="$rig" BULLETFARM_RIG=demo
checker="$T_SCRATCH/receipt-checker"
printf '#!/bin/bash\n[ "$1" = check-receipt ] && [ -f "$2" ] && [ -f "$3" ]\n' > "$checker" && chmod +x "$checker"
export BULLETFARM_CC_BIN="$checker"

flow() { local action="$1"; shift; ruby --disable-gems "$T_ROOT/lib/design-flow.rb" "$action" "$city" demo "$rig" "$base" "$run" "$@"; }
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo "$@"; }
meta() { jq -r --arg id "$1" --arg key "$2" '.[$id].metadata[$key] // empty' "$BF_FIXTURE_DB"; }
patch() { jq "$@" "$BF_FIXTURE_DB" > "$T_SCRATCH/db" && mv -f "$T_SCRATCH/db" "$BF_FIXTURE_DB"; }
reviews() { jq '[.[] | select(.metadata["gc.formula_name"] == "bulletfarm-design-review")] | length' "$BF_FIXTURE_DB"; }
plans() { jq '[.[] | select(.metadata["gc.formula_name"] == "bulletfarm-plan")] | length' "$BF_FIXTURE_DB"; }

# A run whose two questions were answered: q1 by the operator, q2 by default.
answered() { # FLOW PHASE MODE
  git -C "$tree" reset -q --hard "$seed" && git -C "$tree" clean -fdq
  rm -f "${receipts:?}/questions.json" "${receipts:?}/plan-iter.json" "${receipts:?}/review-iter.json"
  jq -n --arg flow "$1" --arg phase "$2" --arg mode "$3" '{
    "demo-run": {id:"demo-run",title:"Feature: export",issue_type:"convoy",status:"open",metadata:{"bf.rig":"demo","bf.flow":$flow,"bf.phase":$phase,
      "bf.mode":$mode,"bf.spec_dir":"specs/export","bf.plan_generation":"1","bf.questions":"ask","bf.crew_policy":"specialists"}},
    "clarify-iter": {id:"clarify-iter",status:"closed",metadata:{"gc.root_bead_id":"wf","bf.run_id":"demo-run","bf.action":"clarify"}},
    "wf-answers": {id:"wf-answers",status:"open",metadata:{"gc.root_bead_id":"wf","gc.step_id":"bulletfarm-plan.answers","bf.action":"answers","bf.run_id":"demo-run"}}
  }' > "$BF_FIXTURE_DB"
  jq -n --arg role "$([ "$1" = direct ] && echo solo || echo architect)" --arg spec "$spec" '{receipt:"bulletfarm/clarify/v1",role:$role,run_id:"demo-run",
    bead_id:"clarify-iter",attempt:1,status:"done",summary:"The spec asks for a CSV export.",spec_dir:$spec,notes:"Records are read in export/records.",
    questions:[{id:"q1",question:"Which separator?",why:"It changes the format.",default:"Comma"},
      {id:"q2",question:"Include archived records?",why:"It changes the query.",default:"No"}]}' > "$T_SCRATCH/clarify.json"
  flow verify-clarify clarify-iter "$T_SCRATCH/clarify.json" >/dev/null 2>&1 &&
    bf answer "$run" --answer 'q1=Semicolon' --defaults >/dev/null 2>&1 || t_fail 'fixture: answer the questions'
}
design() { # TEXT — the Architect's design, still uncommitted
  printf '# Export\n\n%s\n\n```bulletfarm-plan\n%s\n```\n' "$1" '{"schema":2,"token_budget":1000,"not_needed":[],"units":[{"id":"export","role":"backend","tester":true,"title":"Export records","surface":["export/records"],"acceptance":["The export has one line for each record."],"needs":[]}]}' > "$spec/design.md"
}
planned() { # REVISION GENERATION — the Architect's receipt; REVISION "" leaves it out
  jq -n --arg spec "$spec" --arg revision "$1" --argjson generation "$2" --arg mode "$(meta demo-run bf.mode)" \
    --arg sha "$(shasum -a 256 "$spec/design.md" | cut -d' ' -f1)" '{receipt:"bulletfarm/architect/v1",role:"architect",run_id:"demo-run",
    bead_id:"plan-iter",attempt:1,status:"done",summary:"Designed.",mode:$mode,spec_dir:$spec,design_path:($spec + "/design.md"),design_sha256:$sha,
    unit_ids:["export"],single_agent:true,replanned:($generation > 1),dispatch:null} + (if $revision == "" then {} else {answers_revision:($revision | tonumber)} end)' > "$receipts/plan-iter.json"
}
gate() { flow verify "$1" "$receipts/plan-iter.json"; }
finish() { /bin/bash "$T_ROOT/lib/receipt.sh" finish "$city" demo architect "$receipts/plan-iter.json" "$run" plan-iter 1; }
judge() { # VERDICT — the independent review of the design now assigned
  local assignment; assignment="$(meta demo-run bf.review_assignment)"
  patch '. += {"review-iter": {id:"review-iter",status:"closed",metadata:{"gc.attempt":"1","gc.logical_bead_id":"review-step"}},
    "review-step": {id:"review-step",status:"open",metadata:{}}}'
  jq -n --arg spec "$spec" --arg verdict "$1" --arg mode "$(meta demo-run bf.mode)" --argjson generation "$(meta demo-run bf.plan_generation)" \
    --arg sha "$(shasum -a 256 "$spec/design.md" | cut -d' ' -f1)" '{receipt:"bulletfarm/design-reviewer/v1",role:"design-reviewer",run_id:"demo-run",
    bead_id:"review-iter",attempt:1,status:"done",summary:"Review summary.",mode:$mode,spec_dir:$spec,design_path:($spec + "/design.md"),design_sha256:$sha,
    plan_generation:$generation,unit_ids:["export"],verdict:$verdict,findings:(if $verdict == "pass" then [] else [{area:"correctness",unit_id:"export",
      defect:"Large exports are not bounded.",evidence:"The design names no limit.",required_change:"Name the row limit."}] end)}' > "$receipts/review-iter.json"
  flow verify-review "$assignment" "$receipts/review-iter.json"
}

# --- While the design is written: the correction is recorded beside the answer.
answered full planning automatic
before="$(git -C "$tree" rev-parse HEAD)"
design 'Fields are separated by semicolons.'
t_status 'correct an answer while the Architect works' 0 bf correct "$run" --answer 'q1=Tab' --note 'Archived records live in a second store.' --by tester --json
t_eq 'the corrected answer counts' Tab "$(jq -r '.questions[0].answer' <<< "$T_OUT")"
t_eq 'the original is kept' Semicolon "$(jq -r '.questions[0].original_answer' <<< "$T_OUT")"
t_eq 'the other answer is untouched' 'No/null' "$(jq -r '"\(.questions[1].answer)/\(.questions[1].original_answer)"' <<< "$T_OUT")"
t_eq 'both parts are one revision' '1 1' "$(jq -r '[.corrections[].revision | tostring] | join(" ")' <<< "$T_OUT")"
t_eq 'who corrected it' tester "$(jq -r '.corrections[0].by' <<< "$T_OUT")"
committed="$(git -C "$tree" show HEAD:specs/export/questions.md)"
t_contains 'questions.md has the original answer' 'Answer: Semicolon' "$committed"
t_contains 'and the correction below it' 'Corrected answer (revision 1, replaces the one above): Tab' "$committed"
t_contains 'and the fact' 'Archived records live in a second store.' "$committed"
t_contains 'and the findings of the clarify step' 'Records are read in export/records.' "$committed"
t_eq 'in one commit, without the unfinished design' "$before/specs/export/questions.md" \
  "$(git -C "$tree" rev-parse HEAD^)/$(git -C "$tree" show --format= --name-only HEAD)"
t_status 'the questions show it to a person' 0 bf questions "$run"
t_contains 'with what it replaced' 'it was: Semicolon' "$T_OUT"

# --- The Architect who is still at work is told; a review is not spent.
planned '' 1
t_status 'the outdated design cannot be finished' 1 finish
t_contains 'the Architect reads the corrected answer' 'The answer to q1 is now: Tab' "$T_OUT"
t_contains 'and the fact' 'Fact from the operator: Archived records live in a second store.' "$T_OUT"
# The race: the step closed first, and the correction came before its gate.
t_status 'the gate refuses the outdated design' 1 gate 1
t_contains 'its refusal carries the correction to the next attempt' 'The answer to q1 is now: Tab' "$T_OUT"
t_eq 'no review was queued' 0/planning "$(reviews)/$(meta demo-run bf.phase)"
design 'Fields are separated by tabs.'; planned 1 1
t_status 'the design that follows it is accepted' 0 gate 1
t_eq 'and gets its one review' 1/reviewing "$(reviews)/$(meta demo-run bf.phase)"

# --- In review: findings and correction reach the Architect together.
t_status 'add a fact during the review' 0 bf correct "$run" --note 'Exports have at most 1000 rows.' --json
t_eq 'the review goes on' 1/1/reviewing "$(reviews)/$(meta demo-run bf.plan_generation)/$(meta demo-run bf.phase)"
t_status 'the review returns the design' 4 judge revise
note="$(meta demo-run bf.replan_note)"
t_contains 'the revision gets the findings' 'Name the row limit.' "$note"
t_contains 'and the fact' 'Exports have at most 1000 rows.' "$note"
t_not_contains 'but not what the design already follows' 'is now: Tab' "$note"
t_eq 'one revision, no extra review' 1/2/planning "$(reviews)/$(meta demo-run bf.plan_generation)/$(meta demo-run bf.phase)"
design 'Tabs, at most 1000 rows.'; planned 1 2
t_status 'the next design must follow the fact' 1 gate 2
planned 2 2
t_status 'and is reviewed when it does' 0 gate 2
t_eq 'the second review' 2 "$(reviews)"
t_status 'without further corrections a pass is accepted' 0 judge pass
t_eq 'the units start' implementing "$(meta demo-run bf.phase)"
t_status 'a correction after acceptance is refused' 1 bf correct "$run" --note 'Too late' --json
t_contains 'and names rework' "bulletfarm rework $run --note" "$T_OUT"
t_eq 'nothing was recorded' 2 "$(meta demo-run bf.answers_revision)"

# --- A pass for a design the operator corrected meanwhile releases nothing.
answered full planning automatic
design 'Semicolons.'; planned 0 1
t_status 'review the design' 0 gate 1
t_status 'correct during the review' 0 bf correct "$run" --answer 'q2=Yes' --json
t_status 'the passed review returns the design' 4 judge pass
t_eq 'nothing was accepted' 2/planning/ "$(meta demo-run bf.plan_generation)/$(meta demo-run bf.phase)/$(meta demo-run bf.unit_convoy)"
t_contains 'the Architect gets the correction' 'The answer to q2 is now: Yes' "$(meta demo-run bf.replan_note)"

# --- A changed spec file, committed with the correction.
answered full planning automatic
printf 'Export records as CSV with tabs.\n' > "$T_SCRATCH/new.md"
t_status 'correct the spec itself' 0 bf correct "$run" --spec "spec.md=$T_SCRATCH/new.md" --json
t_eq 'on the run branch' 'Export records as CSV with tabs.' "$(git -C "$tree" show HEAD:specs/export/spec.md)"
t_eq 'the checkout is clean' '' "$(git -C "$tree" status --porcelain)"
t_contains 'questions.md names the file' 'spec.md (revision 1)' "$(cat "$spec/questions.md")"
t_status 'a path out of the folder is refused' 1 bf correct "$run" --spec "../export/spec.md=$T_SCRATCH/new.md" --json
t_status 'design.md is refused' 1 bf correct "$run" --spec "design.md=$T_SCRATCH/new.md" --json
t_eq 'refusals record nothing' 1 "$(meta demo-run bf.answers_revision)"

# --- What is not a correction.
t_status 'an unknown question' 1 bf correct "$run" --answer 'q3=Yes' --json
t_status 'the same answer again' 1 bf correct "$run" --answer 'q1=Semicolon' --json
t_contains 'says so' 'already that' "$T_OUT"
t_status 'nothing to record is a usage error' 2 bf correct "$run"
# A correction cut off before the run recorded its revision does not count.
jq '.corrections += [{revision:2,at:"2026-12-08T10:00:00Z",by:"tester",question:"q1",text:"Lost"}]' "$receipts/questions.json" > "$T_SCRATCH/q" && mv -f "$T_SCRATCH/q" "$receipts/questions.json"
t_eq 'a half-recorded correction is not shown' Semicolon "$(bf questions "$run" --json | jq -r '.questions[0].answer')"
t_status 'and giving it again records it' 0 bf correct "$run" --answer 'q1=Pipe' --json
t_eq 'once' 'spec.md Pipe' "$(jq -r '[.corrections[] | .spec // .text] | join(" ")' <<< "$T_OUT")"

# --- A design that waits for approval goes back at once.
answered full planning manual
design 'Semicolons.'; planned 0 1
gate 1 >/dev/null 2>&1; judge pass >/dev/null 2>&1
t_eq 'fixture: the design waits for approval' awaiting_approval "$(meta demo-run bf.phase)"
t_status 'correct it instead of approving' 0 bf correct "$run" --answer 'q1=Tab' --json
t_eq 'the Architect writes a new revision' 2/planning/1 "$(meta demo-run bf.plan_generation)/$(meta demo-run bf.phase)/$(plans)"
t_contains 'from the correction' 'The answer to q1 is now: Tab' "$(meta demo-run bf.replan_note)"

# --- A run that asked nothing takes a fact too.
answered full planning automatic
rm -f "${receipts:?}/questions.json"
t_status 'a fact without questions' 0 bf correct "$run" --note 'Exports are nightly.' --json
t_contains 'is in questions.md' 'Exports are nightly.' "$(cat "$spec/questions.md")"

# --- The run waits for its answers: that is `answer`.
patch '."demo-run".metadata["bf.phase"] = "awaiting_answers"'
t_status 'correct before the answers' 1 bf correct "$run" --note 'Early' --json
t_contains 'names answer' "bulletfarm answer $run" "$T_OUT"

# --- Direct flow: refused while Solo works, taken once the run stopped.
answered direct implementing automatic
patch '."demo-run".metadata["bf.build_workflow"] = "wf" | .wf = {id:"wf",status:"open",metadata:{"gc.kind":"workflow"}}'
t_status 'refused while Solo works' 1 bf correct "$run" --answer 'q1=Tab' --json
t_contains 'names rework' "bulletfarm rework $run --note" "$T_OUT"
t_eq 'and the questions say the same' false "$(bf questions "$run" --json | jq -r .can_correct)"
patch '.wf.status = "closed"'
t_status 'taken when the run stopped' 0 bf correct "$run" --answer 'q1=Tab' --spec "spec.md=$T_SCRATCH/new.md" --json
t_eq 'recorded for the next Solo' 1/Tab "$(meta demo-run bf.answers_revision)/$(jq -r '.questions[0].answer' <<< "$T_OUT")"
# A correction is not Solo's work, and does not hide the work below it.
patch --arg base "$seed" '."demo-run".metadata += {"bf.implementation_base": $base, "bf.start_commit": $base, "bf.target": "main", "bf.tester": "true"}'
solo_gate() {
  jq -n --arg tree "$tree" --arg head "$(git -C "$tree" rev-parse HEAD)" '{worktree:$tree,branch:"bulletfarm/run-demo-run",bead_id:"solo-iter",
    commits:[{sha:$head}],commands:[],acceptance:[],summary:"Implemented."}' > "$receipts/solo-iter.json"
  ruby --disable-gems "$T_ROOT/lib/pipeline-final.rb" "$city" demo "$rig" "$base" "$run" solo "$receipts/solo-iter.json"
}
t_status 'a branch with only corrections is not implemented' 1 solo_gate
t_contains 'says so' 'Solo must implement the spec' "$T_OUT"
printf 'tab\n' > "$tree/export/records"
git -C "$tree" add export && git -C "$tree" -c user.name=Example -c user.email=fixture@example.invalid commit -qm Implement
t_status 'correct once more above the work' 0 bf correct "$run" --note 'Rows are capped.' --json
t_status 'the work below the correction counts' 0 solo_gate
t_eq 'the gate records what Solo followed' 2/testing "$(meta demo-run bf.solo_answers_revision)/$(meta demo-run bf.phase)"

patch '."demo-run".metadata["bf.verified_head"] = "abc"'
t_status 'verified work is not corrected any more' 1 bf correct "$run" --note 'Late' --json
patch '."demo-run".status = "closed"'
t_status 'a finished run is refused' 1 bf correct "$run" --note 'Later' --json
t_contains 'and names rework too' "bulletfarm rework $run" "$T_OUT"
t_done
