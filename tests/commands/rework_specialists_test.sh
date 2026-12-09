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
reset_source full
t_status 'Security unit reworks through its existing specialist mechanism' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo rework demo-run --note 'Recheck malformed input' --unit protect --json
t_eq 'Security rework retains role, tier and criteria' 'security:standard:Reject malformed untrusted input' "$(jq -r '."demo-run-rw-1-unit-protect".metadata | .["bf.implementation_role"]+":"+.["bf.tier"]+":"+(.["bf.security_acceptance"]|fromjson|.[0])' "$BF_FIXTURE_DB")"
t_eq 'Security rework carries ordinary and protection criteria' 2 "$(jq -r '."demo-run-rw-1-unit-protect".metadata["bf.unit_acceptance"] | fromjson | length' "$BF_FIXTURE_DB")"
reset_source full
t_status 'fresh planning round retains the specialist policy' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo rework demo-run --note 'Revisit the design' --json
t_eq 'Architect receives the policy without a numeric crew cap' 'specialists:false' "$(jq -r '."demo-run-plan-2".metadata | .["bf.crew_policy"]+":"+(has("bf.max_hands")|tostring)' "$BF_FIXTURE_DB")"
t_done
