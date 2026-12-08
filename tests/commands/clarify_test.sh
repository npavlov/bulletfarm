. "$(dirname "$0")/../helpers.sh"
# Clarifying questions: the clarify gate records questions.md and closes the
# parked answers step when there are none; otherwise the run waits until
# `bulletfarm answer` records the answers and closes it. Same for both flows.
t_scratch
rig="$T_SCRATCH/rig"; city="$T_SCRATCH/city"; base="$city/worktrees/demo"
tree="$base/demo-run/run"; spec="$tree/specs/export"; run=demo-run
mkdir -p "$rig/specs/export" "$city/.gc/bulletfarm/receipts/$run"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
git init -q "$rig"
printf 'Export records as CSV.\n' > "$rig/specs/export/spec.md"
git -C "$rig" add . && git -C "$rig" -c user.name=Example -c user.email=fixture@example.invalid commit -qm Seed
git -C "$rig" worktree add -qb bulletfarm/run-demo-run "$tree"
seed="$(git -C "$tree" rev-parse HEAD)"
export BF_FIXTURE_DB="$T_SCRATCH/beads.json" GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc"
export BULLETFARM_CITY_DIR="$city" BULLETFARM_RIG_DIR="$rig" BULLETFARM_RIG=demo

reset_db() { # FLOW PHASE
  jq -n --arg flow "$1" --arg phase "$2" '{
    "demo-run": {id:"demo-run",issue_type:"convoy",status:"open",metadata:{"bf.rig":"demo","bf.flow":$flow,"bf.phase":$phase,
      "bf.mode":"manual","bf.spec_dir":"specs/export","bf.plan_generation":"1","bf.questions":"ask"}},
    "clarify-iter": {id:"clarify-iter",status:"closed",metadata:{"gc.root_bead_id":"wf","bf.run_id":"demo-run","bf.action":"clarify"}},
    "wf-answers": {id:"wf-answers",status:"open",metadata:{"gc.root_bead_id":"wf","gc.step_id":"bulletfarm-plan.answers","gc.step_ref":"bulletfarm-plan.answers","bf.action":"answers","bf.run_id":"demo-run"}}
  }' > "$BF_FIXTURE_DB"
  rm -f "$city/.gc/bulletfarm/receipts/$run/questions.json"
}
receipt() { # ROLE COUNT
  jq -n --arg role "$1" --arg spec "$spec" --argjson n "$2" '{receipt:"bulletfarm/clarify/v1",role:$role,run_id:"demo-run",
    bead_id:"clarify-iter",attempt:1,status:"done",summary:"The spec asks for a CSV export of records.",spec_dir:$spec,
    notes:"Records are read in export/records.go.",
    questions:[range(1; $n + 1) | {id:("q" + tostring),question:("Question " + tostring + "?"),
      why:"It changes the file format.",default:("Default " + tostring)}]}' > "$T_SCRATCH/receipt.json"
}
verify() { ruby --disable-gems "$T_ROOT/lib/design-flow.rb" verify-clarify "$city" demo "$rig" "$base" "$run" clarify-iter "$T_SCRATCH/receipt.json"; }
meta() { jq -r --arg id "$1" --arg key "$2" '.[$id].metadata[$key] // empty' "$BF_FIXTURE_DB"; }
status_of() { jq -r --arg id "$1" '.[$id].status' "$BF_FIXTURE_DB"; }
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo "$@"; }

# --- No questions: the run continues at once.
reset_db full planning; receipt architect 0
t_status 'clarify gate accepts a receipt with no questions' 0 verify
t_eq 'answers step closed at once' closed "$(status_of wf-answers)"
t_eq 'phase unchanged' planning "$(meta demo-run bf.phase)"
t_eq 'state none' none "$(meta demo-run bf.questions_state)"
t_contains 'questions.md committed on the run branch' 'No questions' "$(git -C "$tree" show HEAD:specs/export/questions.md)"
t_eq 'questions commit recorded' "$(git -C "$tree" rev-parse HEAD)" "$(meta demo-run bf.questions_commit)"
t_eq 'worktree left clean' '' "$(git -C "$tree" status --porcelain)"

# --- A new attempt after a failed check replaces its unsettled questions.
git -C "$tree" reset -q --hard "$seed"
reset_db full planning; receipt architect 0
jq -n '{bead_id:"clarify-earlier",questions:[]}' > "$city/.gc/bulletfarm/receipts/$run/questions.json"
t_status 'retry replaces questions of a failed attempt' 0 verify
t_eq 'recorded attempt replaced' clarify-iter "$(jq -r .bead_id "$city/.gc/bulletfarm/receipts/$run/questions.json")"
t_status 'retrying the same settled attempt is idempotent' 0 verify
jq '.bead_id = "clarify-later"' "$T_SCRATCH/receipt.json" > "$T_SCRATCH/r.json" && mv -f "$T_SCRATCH/r.json" "$T_SCRATCH/receipt.json"
t_status 'another attempt cannot replace settled questions' 1 verify

# --- Questions: the run waits for the operator.
git -C "$tree" reset -q --hard "$seed"
reset_db full planning; receipt architect 2
t_status 'clarify gate records two questions' 0 verify
t_eq 'answers step stays open' open "$(status_of wf-answers)"
t_eq 'run waits for answers' awaiting_answers "$(meta demo-run bf.phase)"
t_eq 'previous phase kept' planning "$(meta demo-run bf.questions_resume_phase)"
t_eq 'answers step recorded' wf-answers "$(meta demo-run bf.questions_step)"
t_contains 'questions.md shows the open question' 'Answer: awaiting the operator.' "$(cat "$spec/questions.md")"
t_status 'questions are readable' 0 bf questions "$run" --json
t_eq 'waiting state' waiting "$(jq -r .state <<< "$T_OUT")"
t_eq 'two questions' 2 "$(jq '.questions | length' <<< "$T_OUT")"
t_eq 'asker' architect "$(jq -r .role <<< "$T_OUT")"
t_status 'human-readable questions' 0 bf questions "$run"
t_contains 'lists the default' 'Default: Default 2' "$T_OUT"

t_status 'an answer is required for every question without --defaults' 1 bf answer "$run" --answer 'q1=Use semicolons' --json
t_contains 'names the missing question' 'q2 needs an answer' "$T_OUT"
t_eq 'still waiting after a rejected answer' open "$(status_of wf-answers)"
t_status 'unknown question is rejected' 1 bf answer "$run" --answer 'q3=Extra' --defaults --json
t_status 'malformed --answer is a usage error' 2 bf answer "$run" --answer 'nonsense'
t_status 'answer q1 and accept the default for q2' 0 bf answer "$run" --answer 'q1=Use semicolons' --defaults --by tester --json
t_eq 'answered state' answered "$(jq -r .state <<< "$T_OUT")"
t_eq 'operator answer kept' 'Use semicolons' "$(jq -r '.questions[0].answer' <<< "$T_OUT")"
t_eq 'default answer used' 'Default 2' "$(jq -r '.questions[1].answer' <<< "$T_OUT")"
t_eq 'default answer marked' default "$(jq -r '.questions[1].answer_source' <<< "$T_OUT")"
t_eq 'answered by' tester "$(jq -r .answered_by <<< "$T_OUT")"
t_eq 'answers step closed' closed "$(status_of wf-answers)"
t_eq 'phase restored' planning "$(meta demo-run bf.phase)"
committed="$(git -C "$tree" show HEAD:specs/export/questions.md)"
t_contains 'answers committed' 'Answer: Use semicolons' "$committed"
t_contains 'accepted default committed' 'Answer (accepted default): Default 2' "$committed"
t_eq 'worktree clean after answering' '' "$(git -C "$tree" status --porcelain)"
t_status 'a second answer is refused' 1 bf answer "$run" --defaults --json
t_contains 'explains why' 'not waiting for answers' "$T_OUT"

# --- Direct flow: Solo asks with the same contract.
git -C "$tree" reset -q --hard "$seed"
reset_db direct implementing; receipt solo 1
t_status 'Solo questions use the same gate' 0 verify
t_eq 'direct run waits for answers' awaiting_answers "$(meta demo-run bf.phase)"
t_status 'accept every default' 0 bf answer "$run" --defaults --json
t_eq 'direct phase restored' implementing "$(meta demo-run bf.phase)"
t_eq 'direct answers step closed' closed "$(status_of wf-answers)"

# --- Contract violations are retried, not recorded.
reset_db full planning; receipt solo 1
t_status 'role must match the flow' 1 verify
reset_db full planning; receipt architect 2
jq '.questions[1].id = "q3"' "$T_SCRATCH/receipt.json" > "$T_SCRATCH/r.json" && mv -f "$T_SCRATCH/r.json" "$T_SCRATCH/receipt.json"
t_status 'question ids must run q1, q2, ...' 1 verify

# --- The shared schema caps the questions at five.
cc="${BULLETFARM_CC_BIN:-$T_ROOT/control-center/bin/bulletfarm-cc}"
if [ -x "$cc" ]; then
  receipt architect 5
  t_status 'five questions are valid' 0 "$cc" check-receipt "$T_ROOT/agents/clarify.schema.json" "$T_SCRATCH/receipt.json"
  jq '.questions += [{id:"q5",question:"Sixth?",why:"x",default:"y"}]' "$T_SCRATCH/receipt.json" > "$T_SCRATCH/six.json"
  t_status 'six questions are rejected' 1 "$cc" check-receipt "$T_ROOT/agents/clarify.schema.json" "$T_SCRATCH/six.json"
  receipt architect 0
  t_status 'no questions is valid' 0 "$cc" check-receipt "$T_ROOT/agents/clarify.schema.json" "$T_SCRATCH/receipt.json"
fi
t_done
