. "$(dirname "$0")/../helpers.sh"
t_scratch
rig="$T_SCRATCH/rig"; city="$T_SCRATCH/city"; base="$city/worktrees/demo"
tree="$base/demo-run/run"; spec="$tree/specs/protect"; run=demo-run
mkdir -p "$rig/.bulletfarm" "$rig/specs/protect" "$rig/commands/download" "$city/.gc/bulletfarm/profiles/demo"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
git init -q "$rig"
touch "$rig/commands/download/existing" "$rig/specs/protect/spec.md"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["commands/**"]\n[commands]\n' > "$rig/.bulletfarm/profile.toml"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
git -C "$rig" add . && git -C "$rig" -c user.name=Example -c user.email=fixture@example.invalid commit -qm Seed
git -C "$rig" worktree add -qb bulletfarm/run-demo-run "$tree"
export BF_FIXTURE_DB="$T_SCRATCH/beads.json" GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc"
printf '%s\n' '{"demo-run":{"id":"demo-run","issue_type":"convoy","status":"open","metadata":{"bf.rig":"demo","bf.flow":"full","bf.phase":"planning","bf.mode":"manual","bf.spec_dir":"specs/protect","bf.crew_policy":"specialists","bf.plan_generation":"1"}}}' > "$BF_FIXTURE_DB"
plan='{"schema":2,"token_budget":1000,"not_needed":[],"units":[{"id":"protect","role":"security","tester":true,"title":"Validate the download input","surface":["commands/download/existing"],"acceptance":["A valid download keeps its existing behavior."],"security_acceptance":["Malformed untrusted input is rejected before any download starts."],"needs":[]}]}'
printf '# Protect downloads\n\nValidate at the trust boundary.\n\n```bulletfarm-plan\n%s\n```\n' "$plan" > "$spec/design.md"
submit() { ruby --disable-gems "$T_ROOT/lib/design-flow.rb" submit "$city" demo "$rig" "$base" "$run" "$1"; }
t_status 'queue the first independent review' 0 submit 1
assignment="$(jq -r '."demo-run".metadata["bf.review_assignment"]' "$BF_FIXTURE_DB")"
digest="$(shasum -a 256 "$spec/design.md" | cut -d' ' -f1)"
assigned() { jq -r --arg id "$assignment" --arg key "$1" '.[$id].metadata[$key] // "-"' "$BF_FIXTURE_DB"; }
t_eq 'the first review has no earlier one to start from' - "$(assigned bf.previous_review)"
receipt_dir="$city/.gc/bulletfarm/receipts/$run"
mkdir -p "$receipt_dir"
receipt="$receipt_dir/review-iteration.json"
write_review() {
  jq -n --arg digest "$1" --arg verdict "$2" --argjson generation "$3" \
    '{receipt:"bulletfarm/design-reviewer/v1",role:"design-reviewer",run_id:"demo-run",bead_id:"review-iteration",attempt:1,status:"done",summary:(if $verdict=="pass" then "The revised design is sound." else "The trust boundary is incomplete." end),mode:"manual",spec_dir:"'"$spec"'",design_path:"'"$spec/design.md"'",design_sha256:$digest,plan_generation:$generation,unit_ids:["protect"],verdict:$verdict,findings:(if $verdict=="pass" then [] else [{area:"security",unit_id:"protect",defect:"The design does not establish where validation occurs.",evidence:"The stated unit accepts input at the download boundary but its prose omits validation ordering.",required_change:"Name the validation entry point and require rejection before any download side effect."}] end)}' > "$receipt"
}
verify() { ruby --disable-gems "$T_ROOT/lib/design-flow.rb" verify-review "$city" demo "$rig" "$base" "$run" "$1" "$receipt"; }
write_review "$(printf '%064d' 0)" pass 1
t_status 'a verdict for different bytes is rejected' 1 verify "$assignment"
t_eq 'stale verdict does not release approval' reviewing "$(jq -r '."demo-run".metadata["bf.phase"]' "$BF_FIXTURE_DB")"
write_review "$digest" revise 1
printf '%s\n' '{"id":"review-iteration","status":"closed","metadata":{"gc.attempt":"1","gc.logical_bead_id":"review-logical"}}' > "$T_SCRATCH/iteration.json"
# Add the native iteration and logical step to the same fake rig store.
jq '. += {"review-iteration":({"id":"review-iteration","status":"closed","metadata":{"gc.attempt":"1","gc.logical_bead_id":"review-logical"}}),"review-logical":({"id":"review-logical","status":"open","metadata":{}})}' "$BF_FIXTURE_DB" > "$BF_FIXTURE_DB.next" && mv -f "$BF_FIXTURE_DB.next" "$BF_FIXTURE_DB"
checker="$T_SCRATCH/receipt-checker"
printf '#!/bin/bash\n[ "$1" = check-receipt ] && [ -f "$2" ] && [ -f "$3" ]\n' > "$checker"
chmod +x "$checker"
export BULLETFARM_CC_BIN="$checker" GC_BEAD_ID=review-iteration
# gc kills a gate at its timeout and starts the next attempt, so the step must
# be halted before the slow part: cooking the Architect's workflow.
engine="$GC_BIN"; export GC_BIN="$T_SCRATCH/gc-at-cook" BF_FIXTURE_ENGINE="$engine"
cat > "$GC_BIN" <<'FAKE'
#!/bin/bash
[ "$5 $6" != 'formula cook' ] || jq -r '."review-logical".metadata["gc.max_attempts"]' "$BF_FIXTURE_DB" > "$BF_FIXTURE_DB.bound-at-cook"
exec "$BF_FIXTURE_ENGINE" "$@"
FAKE
chmod +x "$GC_BIN"
# --- The engine refuses to cook while the review returns the design: the run is
# replanning with nothing queued, and resume queues that revision once.
store="$BF_FIXTURE_DB"; export BF_FIXTURE_DB="$T_SCRATCH/cut.json"
returned() { # a returned review of design revision 1 whose gate cannot queue the Architect
  jq --arg root "$assignment-workflow" '.[$root] += {status: "open"} | ."review-iteration".metadata["gc.root_bead_id"] = $root' "$store" > "$BF_FIXTURE_DB"
  t_status 'the review gate fails to queue the Architect' 1 env GC_BIN="$T_SCRATCH/gc-no-cook" \
    /bin/bash "$T_ROOT/lib/review-gate.sh" verify "$city" demo "$rig" "$base" "$run" "$assignment"
}
cut_meta() { jq -r --arg id "$1" --arg key "$2" '.[$id].metadata[$key] // "-"' "$BF_FIXTURE_DB"; }
plans() { jq -r '[.[] | select(.metadata["gc.formula_name"] == "bulletfarm-plan")] | length' "$BF_FIXTURE_DB"; }
resume() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo resume "$run" --json; }
cat > "$T_SCRATCH/gc-no-cook" <<FAKE
#!/bin/bash
[ "\$5 \$6" != 'formula cook' ] || { echo 'bead store unavailable' >&2; exit 1; }
exec "$engine" "\$@"
FAKE
chmod +x "$T_SCRATCH/gc-no-cook"
GC_BIN="$engine"
returned
t_eq 'the run is left between two designs' replanning/2 "$(cut_meta demo-run bf.phase)/$(cut_meta demo-run bf.plan_generation)"
t_eq 'with no Architect workflow' 0 "$(plans)"
t_status 'resume fails while the cause lasts' 1 env GC_BIN="$T_SCRATCH/gc-no-cook" \
  "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo resume "$run" --json
t_eq 'and leaves the same revision to queue' replanning/2 "$(cut_meta demo-run bf.phase)/$(cut_meta demo-run bf.plan_generation)"
t_status 'resume queues the missing design round' 0 resume
t_eq 'and says what it did' replan/plan/true "$(jq -r '"\(.resumed)/\(.resumed_step)/\(.spends_tokens)"' <<< "$T_OUT")"
t_eq 'the same revision, with the findings' planning/2/true \
  "$(cut_meta demo-run bf.phase)/$(cut_meta demo-run bf.plan_generation)/$(cut_meta demo-run-plan-2 bf.replan_note | grep -q 'validation entry point' && echo true)"
t_eq 'it is the current planning workflow' demo-run-plan-2-workflow "$(cut_meta demo-run bf.plan_workflow)"
t_status 'resuming again finds nothing to do' 1 resume
t_contains 'and says so' 'nothing to resume' "$T_OUT"
t_eq 'the Architect was queued once' 1/2 "$(plans)/$(cut_meta demo-run bf.plan_generation)"
# The engine cooked the workflow and the write that records it was lost.
jq '."demo-run".metadata["bf.phase"] = "replanning"' "$BF_FIXTURE_DB" > "$T_SCRATCH/lost" && mv -f "$T_SCRATCH/lost" "$BF_FIXTURE_DB"
t_status 'resume after a lost write' 0 resume
t_eq 'takes over the workflow that exists' planning/1 "$(cut_meta demo-run bf.phase)/$(plans)"
export BF_FIXTURE_DB="$store" GC_BIN="$T_SCRATCH/gc-at-cook"
t_status 'material findings return the exact design to the Architect' 1 /bin/bash "$T_ROOT/lib/review-gate.sh" verify "$city" demo "$rig" "$base" "$run" "$assignment"
GC_BIN="$engine"
t_eq 'the review step is halted before the Architect is queued' 1 "$(cat "$BF_FIXTURE_DB.bound-at-cook")"
t_contains 'return reason is visible in gate output' 'validation entry point' "$T_OUT"
t_eq 'Architect revision is queued' planning "$(jq -r '."demo-run".metadata["bf.phase"]' "$BF_FIXTURE_DB")"
t_eq 'planning generation advances' 2 "$(jq -r '."demo-run".metadata["bf.plan_generation"]' "$BF_FIXTURE_DB")"
t_eq 'return reason is retained on the run' true "$(jq -r '."demo-run".metadata["bf.design_review_reason"] | contains("Required change:") | tostring' "$BF_FIXTURE_DB")"
t_eq 'Architect receives the material findings' true "$(jq -r '."demo-run-plan-2".metadata["bf.replan_note"] | contains("validation entry point") | tostring' "$BF_FIXTURE_DB")"
t_eq 'returned review stops its own retry loop' hard "$(jq -r '."review-logical".metadata["gc.failure_class"]' "$BF_FIXTURE_DB")"
t_eq 'the review step gets no further attempt' 1 "$(jq -r '."review-logical".metadata["gc.max_attempts"]' "$BF_FIXTURE_DB")"
t_eq 'returned attempt is halted so gc honours the hard failure' true/fail/hard \
  "$(jq -r '."review-iteration".metadata | "\(.["bf.gate_halted"])/\(.["gc.outcome"])/\(.["gc.failure_class"])"' "$BF_FIXTURE_DB")"
# The gate wrapper passes the refusal on; the halted step (lib/gate-halt.rb)
# gets no further attempt.
jq '."review-iteration".metadata["gc.root_bead_id"]="review-workflow"' "$BF_FIXTURE_DB" > "$BF_FIXTURE_DB.next" && mv -f "$BF_FIXTURE_DB.next" "$BF_FIXTURE_DB"
t_status 'the gate wrapper keeps the exit of a halted revision' 1 ruby --disable-gems "$T_ROOT/lib/gate-output.rb" "$city" demo design-reviewer "$run" \
  /bin/bash -c 'echo "design: revision requested" >&2; exit 1'
t_eq 'no implementation units were created' null "$(jq -r '.["demo-units"]' "$BF_FIXTURE_DB")"
unset GC_BEAD_ID
cp -f "$spec/design.md" "$T_SCRATCH/revision-1.md"
sed -i.bak 's/Validate at the trust boundary./Validate in the command entry point before opening a download./' "$spec/design.md" && rm -f "$spec/design.md.bak"
t_status 'queue review of the Architect revision' 0 submit 2
assignment="$(jq -r '."demo-run".metadata["bf.review_assignment"]' "$BF_FIXTURE_DB")"
digest="$(shasum -a 256 "$spec/design.md" | cut -d' ' -f1)"
t_eq 'the repeated review starts from the previous verdict' "$receipt" "$(assigned bf.previous_review)"
t_status 'and from the exact design it judged' 0 cmp "$T_SCRATCH/revision-1.md" "$(assigned bf.previous_design)"
# What the design is judged against changed: the review is complete again.
cp -f "$spec/design.md" "$T_SCRATCH/revision-2.md"
echo 'Downloads also resume.' > "$spec/spec.md"
sed -i.bak 's/^# Protect downloads/# Protect and resume downloads/' "$spec/design.md" && rm -f "$spec/design.md.bak"
t_status 'queue a review after the spec changed' 0 submit 2
assignment="$(jq -r '."demo-run".metadata["bf.review_assignment"]' "$BF_FIXTURE_DB")"
t_eq 'a changed spec gets a complete review' - "$(assigned bf.previous_review)"
git -C "$tree" checkout -q -- specs/protect/spec.md && cp -f "$T_SCRATCH/revision-2.md" "$spec/design.md"
t_status 'queue the earlier revision again' 0 submit 2
assignment="$(jq -r '."demo-run".metadata["bf.review_assignment"]' "$BF_FIXTURE_DB")"
t_eq 'the worktree has nothing staged by the comparison' '' "$(git -C "$tree" diff --cached --name-only)"
write_review "$digest" pass 2
t_status 'passing re-review releases only manual approval' 0 verify "$assignment"
t_eq 'manual run waits for a person' awaiting_approval "$(jq -r .phase <<< "$T_OUT")"
t_status 'approve the independently reviewed Security plan' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo approve "$run" --json
t_eq 'Security pool is fixed on the unit assignment' security "$(jq -r '."demo-run-unit-protect".metadata["bf.implementation_role"]' "$BF_FIXTURE_DB")"
t_eq 'Security work runs on the standard provider tier' standard "$(jq -r '."demo-run-unit-protect".metadata["bf.tier"]' "$BF_FIXTURE_DB")"
t_eq 'ordinary and Security criteria reach implementation and Tester' true "$(jq -r '."demo-run-unit-protect".metadata["bf.unit_acceptance"] | fromjson | length == 2 | tostring' "$BF_FIXTURE_DB")"
t_eq 'Security criteria remain explicit on the run' 'Malformed untrusted input is rejected before any download starts.' "$(jq -r '."demo-run-unit-protect".metadata["bf.security_acceptance"] | fromjson | .[0]' "$BF_FIXTURE_DB")"
t_eq 'selected Tester uses the tested Security lane' bulletfarm-crew-tested "$(jq -r '.[] | .metadata["gc.formula_name"] | select(. == "bulletfarm-crew-tested")' "$BF_FIXTURE_DB")"
t_eq 'rework and attribution share the stable unit identity' protect "$(jq -r '."demo-run-unit-protect".metadata["bf.unit_id"]' "$BF_FIXTURE_DB")"
t_done
