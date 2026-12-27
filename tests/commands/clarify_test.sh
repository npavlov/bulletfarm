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
t_contains 'and names the verb that corrects one' "bulletfarm correct $run" "$T_OUT"

# --- Direct flow: Solo asks with the same contract.
git -C "$tree" reset -q --hard "$seed"
reset_db direct implementing; receipt solo 1
t_status 'Solo questions use the same gate' 0 verify
t_eq 'direct run waits for answers' awaiting_answers "$(meta demo-run bf.phase)"
t_status 'accept every default' 0 bf answer "$run" --defaults --json
t_eq 'direct phase restored' implementing "$(meta demo-run bf.phase)"
t_eq 'direct answers step closed' closed "$(status_of wf-answers)"

# --- An answer that changes a criterion changes the run's spec with it.
printf 'Example fixture outside the spec folder.\n' > "$T_SCRATCH/outside.md"
git -C "$tree" reset -q --hard "$seed"
mkdir -p "$spec/criteria"
printf 'The file uses commas.\n' > "$spec/criteria/format.md"
printf '#!/bin/sh\n' > "$spec/check.sh" && chmod +x "$spec/check.sh"
ln -s ../../../../outside.md "$spec/linked.md"
ln -s criteria "$spec/linked"
printf 'Design\n' > "$spec/design.md"
git -C "$tree" add . && git -C "$tree" -c user.name=Example -c user.email=fixture@example.invalid commit -qm 'More spec'
base_commit="$(git -C "$tree" rev-parse HEAD)"
new="$T_SCRATCH/new.md"; printf 'The file uses semicolons.\n' > "$new"
ask() { git -C "$tree" reset -q --hard "$base_commit" && git -C "$tree" clean -fdq; reset_db "$1" "$2"; receipt "$3" 1; verify >/dev/null 2>&1; asked_at="$(git -C "$tree" rev-parse HEAD)"; }
for flow in full:planning:architect direct:implementing:solo; do
  IFS=: read -r f phase role <<< "$flow"
  ask "$f" "$phase" "$role"
  t_status "$f: the questions list the files that can be changed" 0 bf questions "$run" --json
  t_eq "$f: only regular files of the spec folder, not the pipeline's own" 'check.sh criteria/format.md spec.md' "$(jq -r '[.spec_files[].path] | join(" ")' <<< "$T_OUT")"
  t_eq "$f: with their text" 'The file uses commas.' "$(jq -r '.spec_files[] | select(.path == "criteria/format.md").content' <<< "$T_OUT")"
  t_status "$f: answer and change the spec" 0 bf answer "$run" --answer 'q1=Use semicolons' --spec "criteria/format.md=$new" --spec "check.sh=$new" --json
  t_eq "$f: the change is on the run branch" 'The file uses semicolons.' "$(git -C "$tree" show HEAD:specs/export/criteria/format.md)"
  t_eq "$f: answers and spec are one commit" "$asked_at" "$(git -C "$tree" rev-parse HEAD^)"
  t_eq "$f: which the run records" "$(git -C "$tree" rev-parse HEAD)" "$(meta demo-run bf.questions_commit)"
  t_eq "$f: the next step reads it in the checkout" 'The file uses semicolons.' "$(cat "$spec/criteria/format.md")"
  t_eq "$f: the checkout is clean" '' "$(git -C "$tree" status --porcelain)"
  t_contains "$f: a file keeps its mode" 100755 "$(git -C "$tree" ls-tree HEAD specs/export/check.sh)"
  t_contains "$f: questions.md names the changed files" 'criteria/format.md, check.sh' "$(cat "$spec/questions.md")"
  t_contains "$f: the findings of the clarify step are kept" 'Records are read in export/records.go.' "$(cat "$spec/questions.md")"
  t_eq "$f: the run was released, not started again" "closed/$phase" "$(status_of wf-answers)/$(meta demo-run bf.phase)"
done
t_eq 'the target branch keeps its spec' 'Export records as CSV.' "$(cat "$rig/specs/export/spec.md")"

# --- Nothing outside the spec folder can be reached, and a refusal writes nothing.
ask full planning architect
refused() { # NAME SPEC NEEDLE
  t_status "$1" 1 bf answer "$run" --answer 'q1=Yes' --spec "$2" --json
  t_contains "$1: says why" "$3" "$T_OUT"
  t_eq "$1: nothing committed, still waiting" "$asked_at/open" "$(git -C "$tree" rev-parse HEAD)/$(status_of wf-answers)"
}
refused 'a path that leads out' "../../../../../outside.md=$new" "not a file of this run's spec folder"
refused 'an absolute path' "$T_SCRATCH/outside.md=$new" "not a file of this run's spec folder"
refused 'a dotted path to a real file' "criteria/../spec.md=$new" "not a file of this run's spec folder"
refused 'a symbolic link' "linked.md=$new" "not a file of this run's spec folder"
refused 'a path through a linked folder' "linked/format.md=$new" "not a file of this run's spec folder"
refused 'a new file' "extra.md=$new" "not a file of this run's spec folder"
refused 'questions.md' "questions.md=$new" 'written by the pipeline'
refused 'design.md in another spelling' "Design.md=$new" 'written by the pipeline'
refused 'the changed criteria' "criteria-changes.md=$new" 'written by the pipeline'
: > "$T_SCRATCH/empty.md"; printf '\377\376' > "$T_SCRATCH/binary.md"
refused 'an empty text' "spec.md=$T_SCRATCH/empty.md" 'is empty'
refused 'a binary text' "spec.md=$T_SCRATCH/binary.md" 'must be UTF-8'
refused 'a missing source' "spec.md=$T_SCRATCH/nowhere.md" 'cannot read'
echo 'Unfinished edit' >> "$spec/spec.md"
refused 'an uncommitted edit is not overwritten' "spec.md=$new" 'uncommitted changes'
git -C "$tree" checkout -q -- specs/export/spec.md
# The committed file, then its folder, was replaced by a link in the checkout.
mv -f "$spec/spec.md" "$T_SCRATCH/kept.md" && ln -s "$T_SCRATCH/outside.md" "$spec/spec.md"
refused 'a file replaced by a link' "spec.md=$new" 'symbolic link'
unlink "$spec/spec.md" && mv -f "$T_SCRATCH/kept.md" "$spec/spec.md"
mv "$spec/criteria" "$T_SCRATCH/kept" && ln -s "$T_SCRATCH" "$spec/criteria" && cp -f "$T_SCRATCH/outside.md" "$T_SCRATCH/format.md"
refused 'a folder replaced by a link' "criteria/format.md=$new" 'symbolic link'
unlink "$spec/criteria" && mv "$T_SCRATCH/kept" "$spec/criteria"
t_eq 'the file outside is untouched' 'Example fixture outside the spec folder.' "$(cat "$T_SCRATCH/outside.md")"
t_status 'malformed --spec is a usage error' 2 bf answer "$run" --defaults --spec nonsense
t_status 'the answer is still accepted afterwards' 0 bf answer "$run" --answer 'q1=Yes' --json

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
