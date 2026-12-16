# A completed QA report must bind observed interactions to every passed or
# failed criterion even when a structurally valid JSON receipt is supplied.
. "$(dirname "$0")/../helpers.sh"
t_scratch
mkdir -p "$T_SCRATCH/rig"
git init -q "$T_SCRATCH/rig"
echo fixture > "$T_SCRATCH/rig/feature"
git -C "$T_SCRATCH/rig" add feature && git -C "$T_SCRATCH/rig" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm Fixture || exit 1
sha="$(git -C "$T_SCRATCH/rig" rev-parse HEAD)"
if [ -z "${BULLETFARM_CC_BIN:-}" ]; then
  export BULLETFARM_CC_BIN="$T_SCRATCH/checker"
  cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
[ "$1" = check-receipt ] && [ -f "$2" ] && [ -f "$3" ] || exit 1
if jq -e '.status=="blocked"' "$3" >/dev/null; then exit 3; fi
FAKE
  chmod +x "$BULLETFARM_CC_BIN"
fi
echo '{"criteria":["Shows the saved value."],"testerScenarios":[]}' > "$T_SCRATCH/criteria.json"
digest="$(shasum -a 256 "$T_SCRATCH/criteria.json" | cut -d' ' -f1)"
echo '{"scenarios":[{"id":"saved-value","criterion":"Shows the saved value.","driver":"http","action":"GET /item","expected":"The saved value is returned."}]}' > "$T_SCRATCH/plan.json"
plan_digest="$(shasum -a 256 "$T_SCRATCH/plan.json" | cut -d' ' -f1)"
echo '{"id":"1234567890abcdef12345678","kind":"http","scenario_id":"saved-value","bead_id":"demo-step","attempt":1,"action":"GET /item","method":"GET","path":"/item","status":200}' > "$T_SCRATCH/interactions.jsonl"
# The HTTP driver cannot bypass the planning gate.
t_status 'HTTP driver refuses execution before a validated plan exists' 1 \
  ruby --disable-gems "$T_ROOT/commands/qa/drive.rb" "$T_SCRATCH" demo demo-qa saved-value demo-step 1 GET /item
t_contains 'pre-plan refusal names the plan' 'validated Manual QA plan' "$T_OUT"
check_plan() {
  ruby -r "$T_ROOT/commands/qa/qa.rb" -e '
    root, dir, sha, digest = ARGV
    flow = ManualQA.new(dir, "demo", root, dir, "demo-source")
    flow.check_plan(File.join(dir, "plan-input"), {"gc.attempt"=>1}, {"bf.qa_head"=>sha,"bf.qa_expected"=>digest}, dir, "demo-qa", "demo-step")
  ' "$T_SCRATCH/rig" "$T_SCRATCH" "$sha" "$digest"
}
jq -n --arg head "$sha" '{receipt:"bulletfarm/qa-plan/v1",role:"qa-planner",source_run_id:"demo-source",run_id:"demo-qa",bead_id:"demo-step",attempt:1,head_sha:$head,status:"done",summary:"Planned.",scenarios:[{id:"saved-value",criterion:"Shows the saved value.",driver:"http",action:"GET /item",expected:"The saved value is returned."}]}' > "$T_SCRATCH/plan-input"
t_status 'criterion-linked plan validates' 0 check_plan
jq '.scenarios += [.scenarios[0]]' "$T_SCRATCH/plan-input" > "$T_SCRATCH/plan.changed"
mv -f "$T_SCRATCH/plan.changed" "$T_SCRATCH/plan-input"
t_status 'duplicate scenario IDs rejected' 1 check_plan
jq '.scenarios=[.scenarios[0]] | .scenarios[0].criterion="Another criterion"' "$T_SCRATCH/plan-input" > "$T_SCRATCH/plan.changed"
mv -f "$T_SCRATCH/plan.changed" "$T_SCRATCH/plan-input"
t_status 'plan must cover the exact assigned criterion' 1 check_plan
jq -n --arg head "$sha" '{receipt:"bulletfarm/qa-plan/v1",role:"qa-planner",source_run_id:"demo-source",run_id:"demo-qa",bead_id:"demo-step",attempt:1,head_sha:$head,status:"done",summary:"Planned.",scenarios:[{id:"saved-value",criterion:"Shows the saved value.",driver:"http",action:"GET /item",expected:"The saved value is returned."}]}' > "$T_SCRATCH/plan-input"
jq -n --arg head "$sha" '{receipt:"bulletfarm/manual-qa/v1",role:"manual-qa",source_run_id:"demo-source",run_id:"demo-qa",bead_id:"demo-step",attempt:1,head_sha:$head,status:"done",summary:"Observed all criteria.",criteria:[{scenario_id:"saved-value",criterion:"Shows the saved value.",result:"fail",action:"GET /item",evidence:"The service returned an empty response.",interaction_ids:["1234567890abcdef12345678"]}]}' > "$T_SCRATCH/report"
check() {
  ruby -r "$T_ROOT/commands/qa/qa.rb" -e '
    root, dir, sha, digest, plan_digest = ARGV
    flow = ManualQA.new(dir, "demo", root, dir, "demo-source")
    flow.check_report(File.join(dir, "input"), {}, {"bf.qa_tree"=>root, "bf.qa_head"=>sha,"bf.qa_expected"=>digest,"bf.qa_plan"=>File.join(dir,"plan.json"),"bf.qa_plan_sha256"=>plan_digest}, dir, "demo-qa", "demo-step")
  ' "$T_SCRATCH/rig" "$T_SCRATCH" "$sha" "$digest" "$plan_digest"
}
input() { jq "$1" "$T_SCRATCH/report" > "$T_SCRATCH/input"; }
input '.'
t_status 'observed failing criterion completes QA' 0 check
input '.criteria[0].interaction_ids=[]'
t_status 'unobserved failure rejected' 1 check
input '.criteria[0].interaction_ids=["fff"]'
t_status 'invented interaction rejected' 1 check
cp -f "$T_SCRATCH/interactions.jsonl" "$T_SCRATCH/interactions.base"
for binding in 'scenario_id="another-scenario"' 'bead_id="another-attempt"' 'attempt=2' 'action="GET /other"'; do
  jq ".${binding}" "$T_SCRATCH/interactions.base" > "$T_SCRATCH/interactions.jsonl"
  input '.'
  t_status "evidence with changed ${binding%%=*} rejected" 1 check
done
cat "$T_SCRATCH/interactions.base" "$T_SCRATCH/interactions.base" > "$T_SCRATCH/interactions.jsonl"
input '.'
t_status 'duplicate interaction IDs are ambiguous and rejected' 1 check
cp -f "$T_SCRATCH/interactions.base" "$T_SCRATCH/interactions.jsonl"
input '.criteria[0].criterion="Different scenario"'
t_status 'missing original criterion rejected' 1 check
input '.criteria[0].result="untested" | del(.criteria[0].interaction_ids)'
t_status 'unsupported scenario may be untested with an explanation' 0 check
input '.criteria[0].scenario_id="other-scenario"'
t_status 'result must match the planned scenario' 1 check
input '.criteria[0].scenario_id="saved-value"'
jq '.scenarios[0].driver="browser"' "$T_SCRATCH/plan.json" > "$T_SCRATCH/plan.changed"
mv -f "$T_SCRATCH/plan.changed" "$T_SCRATCH/plan.json"
t_status 'changed plan is rejected before accepting evidence' 1 check
jq '.scenarios[0].driver="http"' "$T_SCRATCH/plan.json" > "$T_SCRATCH/plan.changed"
mv -f "$T_SCRATCH/plan.changed" "$T_SCRATCH/plan.json"
input '.head_sha="aa"'
t_status 'stale report rejected' 1 check
input '.'
printf 'edited' >> "$T_SCRATCH/rig/feature"
t_status 'changed tracked code rejected' 1 check
# Full-flow criteria come from the committed design; Tester handoffs add the
# cross-unit scenarios that could not be observed before integration.
rig="$T_SCRATCH/rig"; spec="$rig/specs/export"; city="$T_SCRATCH/city"
mkdir -p "$spec" "$rig/.bulletfarm" "$rig/commands/download" "$city/.gc/bulletfarm/profiles/demo"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["export/**","tests/**","commands/**"]\n[commands]\n' > "$rig/.bulletfarm/profile.toml"
touch "$rig/commands/download/existing"
{ echo '# Export'; echo 'Stream stored records.'
  awk '/^```bulletfarm-plan$/ {take=1} take {print} take && /^```$/ {exit}' "$T_ROOT/docs/design.md"
} > "$spec/design.md"
git -C "$rig" add .
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
source_receipts="$city/.gc/bulletfarm/receipts/demo-source"
mkdir -p "$source_receipts"
printf '%s\n' '{"role":"tester","status":"done","run_id":"demo-source","manual_qa":[{"criterion":"Two clients observe the same result.","reason":"Requires the running preview."}]}' > "$source_receipts/test.json"
export BF_FIXTURE_DB="$T_SCRATCH/records" GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc"
jq -n --arg file "$source_receipts/test.json" '{unit:{id:"unit",metadata:{"bf.run_id":"demo-source","bf.unit_id":"encoder","bf.unit_paths":"[]","bf.tester_receipt":$file}}}' > "$BF_FIXTURE_DB"
full() {
  ruby -r "$T_ROOT/commands/qa/qa.rb" -e '
    city, rig, spec, digest, policy=ARGV
    flow=ManualQA.new(city,"demo",rig,"/unused","demo-source")
    metadata = {"bf.flow"=>"full", "bf.design_sha256"=>digest}
    metadata.merge!(policy == "legacy" ? {"bf.max_hands"=>4} : {"bf.crew_policy"=>"specialists"})
    puts JSON.generate(flow.criteria(metadata,rig,spec))
  ' "$city" "$rig" "$spec" "$1" "${2:-specialists}"
}
design_sha="$(shasum -a 256 "$spec/design.md" | cut -d' ' -f1)"
t_status 'full-flow accepted design and Tester handoff readable' 0 full "$design_sha"
t_status 'both planned unit criteria and deferred QA scenario retained' 0 jq -e '
  (.criteria|length)>2 and (.criteria|index("Two clients observe the same result."))!=null' <<< "$T_OUT"
t_status 'unaccepted design cannot replace criteria' 1 full incorrect
# Retained runs keep their approved plan and the cap recorded at dispatch.
ruby -rjson -e '
  path = ARGV.fetch(0)
  design = File.read(path).sub(/^```bulletfarm-plan\n(.*?)\n```/m) do
    plan = JSON.parse($1)
    plan["schema"] = 1
    plan["crew"] = plan["units"].length
    plan["units"].each { |unit| unit.delete("role"); unit.delete("tester") }
    "```bulletfarm-plan\n#{JSON.generate(plan)}\n```"
  end
  File.write(path, design)
' "$spec/design.md"
legacy_sha="$(shasum -a 256 "$spec/design.md" | cut -d' ' -f1)"
t_status 'published legacy design still supplies Manual QA criteria' 0 full "$legacy_sha" legacy

# A gate that cannot check the plan ends this QA run: nothing after it starts,
# so the run is closed with the reason and its preview does not stay up.
city="$T_SCRATCH/city"; mkdir -p "$city/.gc/bulletfarm/receipts/demo-qa"
cp -f "$T_SCRATCH/plan-input" "$city/.gc/bulletfarm/receipts/demo-qa/demo-step.json"
printf '#!/bin/bash\necho "check-receipt: no space left on device" >&2; exit 9\n' > "$T_SCRATCH/broken-checker" && chmod +x "$T_SCRATCH/broken-checker"
export BF_FIXTURE_DB="$T_SCRATCH/db" GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc"
jq -n --arg head "$sha" '{
  "demo-qa":{id:"demo-qa",status:"open",issue_type:"convoy",metadata:{"bf.qa_source":"demo-source","bf.qa_head":$head,"bf.qa_state":"running"}},
  "demo-step":{id:"demo-step",status:"closed",metadata:{"bf.run_id":"demo-qa","bf.qa_source":"demo-source","bf.role":"qa-planner","gc.step_id":"plan","gc.attempt":1,"gc.logical_bead_id":"demo-control"}},
  "demo-control":{id:"demo-control",status:"open",metadata:{"gc.check_timeout":"5m"}}}' > "$BF_FIXTURE_DB"
t_status 'a QA gate without a working receipt checker' 75 env GC_BEAD_ID=demo-step BULLETFARM_CC_BIN="$T_SCRATCH/broken-checker" \
  ruby --disable-gems "$T_ROOT/commands/qa/qa.rb" gate "$city" demo "$T_SCRATCH/rig" "$T_SCRATCH" demo-source 1 demo-qa
t_eq 'closes the QA run as blocked' closed/blocked "$(jq -r '."demo-qa"|"\(.status)/\(.metadata["bf.qa_state"])"' "$BF_FIXTURE_DB")"
t_contains 'with the reason' 'The QA gate could not check the receipt: QA receipt checker is unavailable' "$(jq -r '."demo-qa".metadata["bf.qa_message"]' "$BF_FIXTURE_DB")"
t_done
