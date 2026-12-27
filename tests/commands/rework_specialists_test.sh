. "$(dirname "$0")/../helpers.sh"
t_scratch
BF_TEST_REWORK_POLICY=specialists
. "$T_ROOT/tests/fixtures/pipeline/rework-setup.sh"
reset_source full
rework() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo rework demo-run --note 'Verify the view' --unit view --json; }
t_status 'rework selects the approved unit and Tester' 0 rework
t_eq 'only the frontend unit is selected' 'view:frontend:true' "$(jq -r '[.[]|.metadata|select(.["bf.implementation_role"])|[.["bf.unit_id"],.["bf.implementation_role"],.["bf.tester"]]|join(":")]|join(",")' "$BF_FIXTURE_DB")"
t_eq 'native lane selects the tested workflow' bulletfarm-crew-tested "$(jq -r '.[]|.metadata["gc.formula_name"]|select(. == "bulletfarm-crew-tested")' "$BF_FIXTURE_DB")"
t_eq 'Integrator waits for this generation' demo-run-rw-1-pass-view "$(jq -r '."demo-workflow-iteration".dependencies[] | .id | select(endswith("pass-view"))' "$BF_FIXTURE_DB")"
t_eq 'checkout base is the published revision' "$sha" "$(jq -r '."demo-run-rw-1-unit-view".metadata["bf.base_commit"]' "$BF_FIXTURE_DB")"
t_eq 'old prerequisites are already published' '[]' "$(jq -r '."demo-run-rw-1-unit-view".metadata["bf.unit_needs"]' "$BF_FIXTURE_DB")"
t_status 'repeated request resumes the same handoff' 0 rework
t_eq 'crew handoff closed after dispatch' closed "$(jq -r '."demo-run-rw-1-crew-ready".status' "$BF_FIXTURE_DB")"

# The final gate records what verified every criterion of the design: each
# unit's from the latest round that built it, so a unit this rework did not
# touch keeps its earlier receipts.
R="$T_SCRATCH/receipts"; mkdir -p "$R"
claim() { jq -n --arg c "$1" --arg t "$2" '{commands: [{name: "test", command: "true", exit_code: 0}], acceptance: [{criterion: $c, commands: ["test"], test_ids: [$t], evidence: "e"}]}'; }
claim 'Read a value' TestRead > "$R/io.json"
claim 'Display a value' TestFirstRound > "$R/view-1.json"
claim 'Display a value' TestRework > "$R/view-2.json"
jq -n '{commands: [], acceptance: [], manual_qa: [{criterion: "Both fields agree", reason: "needs the whole feature"}]}' > "$R/view-tester.json"
jq --arg r "$R" 'def unit($id; $role; $tester): {"bf.run_id": "demo-run", "bf.unit_id": $id, "bf.unit_paths": "[]", "bf.implementation_role": $role, "bf.tester": $tester};
  ."demo-run-unit-io" = {id: "demo-run-unit-io", status: "closed", metadata: (unit("io"; "fullstack"; "false") + {"bf.implementer_receipt": "\($r)/io.json"})} |
  ."demo-run-unit-view" = {id: "demo-run-unit-view", status: "closed", metadata: (unit("view"; "frontend"; "true") + {"bf.implementer_receipt": "\($r)/view-1.json"})} |
  ."demo-run-rw-1-unit-view".metadata += {"bf.implementer_receipt": "\($r)/view-2.json", "bf.tester_receipt": "\($r)/view-tester.json"}' "$BF_FIXTURE_DB" > "$T_SCRATCH/db" && mv -f "$T_SCRATCH/db" "$BF_FIXTURE_DB"
t_status 'the final gate records the criteria of the whole design' 0 ruby --disable-gems -e 'require ARGV.shift
  gate = RunGate.new(*ARGV)
  gate.with_run { gate.record_verification("a" * 40, [{"name" => "test", "command" => "true", "exit_code" => 0}], []) }' \
  "$T_ROOT/lib/pipeline-final.rb" "$city" demo "$rig" "$(cd "$base" && pwd -P)" demo-run
criterion() { jq -r --arg c "$1" '."demo-run".metadata["bf.verification"] | fromjson | .criteria[] | select(.criterion == $c) |
  "\(.unit):\(.state):\((.verified_by // []) | map("\(.role) \(.command) \(.tests | join(","))") | join(";"))\(.reason // "")"' "$BF_FIXTURE_DB"; }
t_eq 'a unit outside the rework keeps its receipt' 'io:verified:fullstack test TestRead' "$(criterion 'Read a value')"
t_eq 'a reworked unit has this round'"'"'s' 'view:verified:frontend test TestRework' "$(criterion 'Display a value')"
t_eq 'a Tester scenario is left to Manual QA' 'view:manual_qa:needs the whole feature' "$(criterion 'Both fields agree')"
t_eq 'protection criteria are listed, here without a receipt' 'protect:not_recorded:' "$(criterion 'Reject malformed untrusted input')"
t_eq 'the scenario list still names it' 'Both fields agree' "$(jq -r '."demo-run".metadata["bf.verification"] | fromjson | .manual_qa | map(.criterion) | join(",")' "$BF_FIXTURE_DB")"
# A light rework of the published run: Solo's receipt adds to the units', and a
# changed criterion counts in its new text only.
claim 'Show a value and its unit' TestLight > "$R/solo.json"
jq --arg r "$R" --arg changes '[{"original":"Display a value","changed":"Show a value and its unit","round":2,"at":"2026-01-02T03:04:05Z"}]' \
  '."demo-run".metadata += {"bf.rework_light": "true", "bf.solo_receipt": "\($r)/solo.json", "bf.criteria_changes": $changes}' "$BF_FIXTURE_DB" > "$T_SCRATCH/db" && mv -f "$T_SCRATCH/db" "$BF_FIXTURE_DB"
t_status 'the final gate records the criteria after a light rework' 0 ruby --disable-gems -e 'require ARGV.shift
  gate = RunGate.new(*ARGV)
  gate.with_run { gate.record_verification("b" * 40, [{"name" => "test", "command" => "true", "exit_code" => 0}], []) }' \
  "$T_ROOT/lib/pipeline-final.rb" "$city" demo "$rig" "$(cd "$base" && pwd -P)" demo-run
t_eq 'Solo verified the changed criterion, for its unit' 'view:verified:solo test TestLight' "$(criterion 'Show a value and its unit')"
t_eq 'its original is not listed' '' "$(criterion 'Display a value')"
t_eq 'the other units keep their evidence' 'io:verified:fullstack test TestRead' "$(criterion 'Read a value')"
reset_source full
t_status 'Security unit reworks through its existing specialist mechanism' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo rework demo-run --note 'Recheck malformed input' --unit protect --json
t_eq 'Security rework retains role, tier and criteria' 'security:standard:Reject malformed untrusted input' "$(jq -r '."demo-run-rw-1-unit-protect".metadata | .["bf.implementation_role"]+":"+.["bf.tier"]+":"+(.["bf.security_acceptance"]|fromjson|.[0])' "$BF_FIXTURE_DB")"
t_eq 'Security rework carries ordinary and protection criteria' 2 "$(jq -r '."demo-run-rw-1-unit-protect".metadata["bf.unit_acceptance"] | fromjson | length' "$BF_FIXTURE_DB")"
reset_source full
t_status 'fresh planning round retains the specialist policy' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo rework demo-run --note 'Revisit the design' --json
t_eq 'Architect receives the policy without a numeric crew cap' 'specialists:false' "$(jq -r '."demo-run-plan-2".metadata | .["bf.crew_policy"]+":"+(has("bf.max_hands")|tostring)' "$BF_FIXTURE_DB")"
reset_source full
jq --arg v '{"criteria":[{"criterion":"Read a value","unit":"io","state":"verified"},{"criterion":"Display a value","unit":"view","state":"verified"}]}' \
  '."demo-run".metadata["bf.verification"] = $v' "$BF_FIXTURE_DB" > "$T_SCRATCH/db" && mv -f "$T_SCRATCH/db" "$BF_FIXTURE_DB"
changed() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo rework demo-run --note 'Read both' --unit io --criterion "$1" --becomes 'Read two values' --json; }
t_status 'a unit that is not selected keeps its criteria' 1 changed 'Display a value'
t_status 'a selected unit takes a changed criterion' 0 changed 'Read a value'
t_eq 'it is assigned the new text' '["Read two values"]' "$(jq -r '."demo-run-rw-1-unit-io".metadata["bf.unit_acceptance"]' "$BF_FIXTURE_DB")"
t_eq 'and starts from the commit that records the change' "$(jq -r '."demo-run".metadata["bf.criteria_commit"]' "$BF_FIXTURE_DB")" \
  "$(jq -r '."demo-run-rw-1-unit-io".metadata["bf.base_commit"]' "$BF_FIXTURE_DB")"
t_done
