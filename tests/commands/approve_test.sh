. "$(dirname "$0")/../helpers.sh"
t_scratch
rig="$T_SCRATCH/rig"; city="$T_SCRATCH/city"; base="$city/worktrees/demo"
tree="$base/demo-run/run"; spec="$tree/specs/export"; run=demo-run
mkdir -p "$rig/.bulletfarm" "$rig/specs/export" "$rig/commands/download" "$city/.gc/bulletfarm/profiles/demo"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
git init -q "$rig"
touch "$rig/commands/download/existing" "$rig/specs/export/spec.md"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["commands/**","tests/**","export/**"]\n[commands]\n' > "$rig/.bulletfarm/profile.toml"
ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$rig/.bulletfarm/profile.toml" > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
git -C "$rig" add . && git -C "$rig" -c user.name=Example -c user.email=fixture@example.invalid commit -qm "Seed"
git -C "$rig" worktree add -qb bulletfarm/run-demo-run "$tree"
export BF_FIXTURE_DB="$T_SCRATCH/beads.json" GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc"
printf '%s\n' '{"demo-run":{"id":"demo-run","issue_type":"convoy","status":"open","metadata":{"bf.rig":"demo","bf.flow":"full","bf.phase":"planning","bf.mode":"manual","bf.spec_dir":"specs/export","bf.max_hands":"2","bf.plan_generation":"1"}}}' > "$BF_FIXTURE_DB"
export BULLETFARM_CITY_DIR="$city" BULLETFARM_RIG_DIR="$rig" BULLETFARM_RIG=demo
# Dispatch pins the confirmed profile on the run.
confirmed="$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
jq --arg digest "$(cat "$confirmed")" '."demo-run".metadata["bf.profile_sha256"]=$digest' "$BF_FIXTURE_DB" > "$T_SCRATCH/pinned" && mv -f "$T_SCRATCH/pinned" "$BF_FIXTURE_DB"
cp -f "$BF_FIXTURE_DB" "$T_SCRATCH/original-db"
design() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo design "$run" "$@" --json; }
jq '."demo-run".metadata |= (del(.["bf.spec_dir"]) | .["bf.phase"]="preparing")' "$T_SCRATCH/original-db" > "$BF_FIXTURE_DB"
t_status 'design state is readable before the run worktree is prepared' 0 design
t_eq 'partial dispatch exposes its current phase' preparing "$(jq -r .phase <<< "$T_OUT")"
cp -f "$T_SCRATCH/original-db" "$BF_FIXTURE_DB"
submit() { ruby --disable-gems "$T_ROOT/lib/design-flow.rb" submit "$city" demo "$rig" "$base" "$run" "$1"; }
approve() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo approve "$run" --json; }
review_pass() {
  digest="$(shasum -a 256 "$spec/design.md" | cut -d' ' -f1)"
  assignment="$(jq -r '."demo-run".metadata["bf.review_assignment"]' "$BF_FIXTURE_DB")"
  mode="$(jq -r '."demo-run".metadata["bf.mode"]' "$BF_FIXTURE_DB")"
  generation="$(jq -r '."demo-run".metadata["bf.plan_generation"] | tonumber' "$BF_FIXTURE_DB")"
  receipt="$T_SCRATCH/review.json"
  jq -n --arg digest "$digest" --arg mode "$mode" --arg spec "$spec" --argjson generation "$generation" \
    '{receipt:"bulletfarm/design-reviewer/v1",role:"design-reviewer",run_id:"demo-run",bead_id:"review-iteration",attempt:1,status:"done",summary:"The design is implementable and verifiable.",mode:$mode,spec_dir:$spec,design_path:($spec+"/design.md"),design_sha256:$digest,plan_generation:$generation,unit_ids:["encoder","download"],verdict:"pass",findings:[]}' > "$receipt"
  ruby --disable-gems "$T_ROOT/lib/design-flow.rb" verify-review "$city" demo "$rig" "$base" "$run" "$assignment" "$receipt"
}
sample="$(awk '/^```bulletfarm-plan$/ {take=1; next} take && /^```$/ {exit} take {print}' "$T_ROOT/docs/design.md")"
{
  printf '# Export records\n\n```bulletfarm-plan\n'
  jq '.schema=1 | .crew=(.units|length) | .units |= map(del(.role,.tester))' <<< "$sample"
  printf '```\n'
} > "$spec/design.md"
# The operator approves a changed profile while this run is in progress. The
# run keeps the profile it started with: its design checks, review and
# approval below all read it.
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["**"]\n[commands]\ntest="true"\n' | shasum -a 256 | cut -d' ' -f1 > "$confirmed"
t_status 'cannot approve before submission' 1 approve
t_status 'stale planning generation cannot submit' 1 submit 0
t_status 'manual submission waits for independent review' 0 submit 1
t_eq 'reviewing phase' reviewing "$(jq -r .phase <<< "$T_OUT")"
t_status 'unreviewed design cannot be approved' 1 approve
t_status 'review submission retry reuses the pinned assignment' 0 submit 1
t_status 'passing review releases the human gate' 0 review_pass
t_eq 'waiting phase' awaiting_approval "$(jq -r .phase <<< "$T_OUT")"
cp -f "$BF_FIXTURE_DB" "$T_SCRATCH/awaiting-db"
t_status 'send-back accepts an omitted explanation' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo send-back "$run" --json
t_eq 'default revision request is recorded' 'Revise the current design.' "$(jq -r '."demo-run-plan-2".metadata["bf.replan_note"]' "$BF_FIXTURE_DB")"
cp -f "$T_SCRATCH/awaiting-db" "$BF_FIXTURE_DB"
send_back() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo send-back "$run" --note "$1" --json; }
note='Handle input containing a newline.'
t_status 'send-back queues the Architect' 0 send_back "$note"
t_eq 'new generation' 2 "$(jq -r .plan_generation <<< "$T_OUT")"
t_eq 'note is passed precisely' "$note" "$(jq -r '."demo-run-plan-2".metadata["bf.replan_note"]' "$BF_FIXTURE_DB")"
t_eq 'same spec folder' "$spec" "$(jq -r '."demo-run-plan-2".metadata["bf.spec_dir"]' "$BF_FIXTURE_DB")"
t_status 'duplicate send-back reuses assignment' 0 send_back "$note"
t_status 'previous assignment cannot approve a replan' 1 submit 1
t_status 'reviewer waits for the revised design' 1 approve
t_status 'current assignment submits revision for re-review' 0 submit 2
t_status 'reviewer waits for the revised design verdict' 1 approve
t_status 'passing revised review restores approval' 0 review_pass
cp -f "$spec/design.md" "$T_SCRATCH/valid"
printf 'Broken design.\n' > "$spec/design.md"
t_status 'reject invalid operator edit' 1 approve
t_eq 'gate remains open' open "$(jq -r '."demo-approval".status' "$BF_FIXTURE_DB")"
sed '1s/.*/# Edited design/' "$T_SCRATCH/valid" > "$spec/design.md"
touch "$tree/unrelated"
git -C "$tree" add unrelated
t_status 'read the current design' 0 design
digest="$(jq -r .sha256 <<< "$T_OUT")"
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
phase() { jq -r '."demo-run".metadata["bf.phase"]' "$BF_FIXTURE_DB"; }
# An edit the plan checks refuse is not written, and queues no review.
printf 'Broken design.\n' > "$T_SCRATCH/broken"
t_status 'refuse an edit the plan checks reject' 1 design --file "$T_SCRATCH/broken" --if-sha256 "$digest"
t_contains 'refusal names the plan problem' 'bulletfarm-plan fence' "$T_OUT"
t_eq 'refused edit leaves design.md untouched' "$digest" "$(sha "$spec/design.md")"
t_eq 'refused edit queues no review' awaiting_approval "$(phase)"
t_eq 'no temporary file is left' '' "$(find "$spec" -name '.design*')"
cp -f "$BF_FIXTURE_DB" "$T_SCRATCH/before-save"
# A valid edit whose review cannot be queued puts the previous revision back.
sed '1s/$/, queued/' "$spec/design.md" > "$T_SCRATCH/queued"
generation="$(jq -r '."demo-run".metadata["bf.plan_generation"]' "$BF_FIXTURE_DB")"
blocker="demo-run-review-$generation-$(sha "$T_SCRATCH/queued")"
jq --arg id "$blocker" '.[$id]={id:$id,issue_type:"task",status:"open",metadata:{"bf.run_id":"another"}}' "$BF_FIXTURE_DB" > "$T_SCRATCH/blocked-db" && mv -f "$T_SCRATCH/blocked-db" "$BF_FIXTURE_DB"
t_status 'a save whose review cannot be queued fails' 1 design --file "$T_SCRATCH/queued" --if-sha256 "$digest"
t_contains 'with the reason' 'different metadata' "$T_OUT"
t_eq 'and restores the previous revision' "$digest" "$(sha "$spec/design.md")"
cp -f "$T_SCRATCH/before-save" "$BF_FIXTURE_DB"
# Saving an unchanged revision that never passed review starts its review.
cp -f "$spec/design.md" "$T_SCRATCH/unchanged"
t_status 'review the unreviewed revision as it is' 0 design --file "$T_SCRATCH/unchanged" --if-sha256 "$digest"
t_eq 'it is now under review' reviewing "$(jq -r .phase <<< "$T_OUT")"
t_eq 'of this exact revision' "$digest" "$(jq -r .review_design_sha256 <<< "$T_OUT")"
cp -f "$T_SCRATCH/before-save" "$BF_FIXTURE_DB"
t_status 'conflicting edit preserved' 1 design --file "$T_SCRATCH/valid" --if-sha256 "$(printf '%064d' 0)"
cp -f "$spec/design.md" "$T_SCRATCH/edited"
printf '\n' >> "$T_SCRATCH/edited"
t_status 'replace the reviewed revision' 0 design --file "$T_SCRATCH/edited" --if-sha256 "$digest"
t_eq 'operator edit invalidates the previous verdict' reviewing "$(jq -r .phase <<< "$T_OUT")"
t_status 'edited revision cannot bypass independent review' 1 approve
t_status 'independently review the edited revision' 0 review_pass
t_status 'refuse unseen revision on guarded approval' 1 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo approve "$run" --if-sha256 "$(printf '%064d' 0)" --json
t_status 'approve reviewed edited plan with the run profile' 0 approve
rev="$(git -C "$tree" rev-parse HEAD)"
t_eq 'accept exact revision' "$rev" "$(jq -r .design_commit <<< "$T_OUT")"
t_eq 'edit in commit' '# Edited design' "$(git -C "$tree" show HEAD:specs/export/design.md | head -1)"
t_eq 'only design committed' specs/export/design.md "$(git -C "$tree" diff --name-only HEAD^ HEAD)"
t_eq 'other staged changes survive' unrelated "$(git -C "$tree" diff --cached --name-only)"
t_eq 'gate resolved' closed "$(jq -r '."demo-approval".status' "$BF_FIXTURE_DB")"
t_status 'retry accepted gate' 0 approve
t_eq 'no duplicate commit' "$rev" "$(git -C "$tree" rev-parse HEAD)"
t_eq 'manual approval starts native implementation' implementing "$(jq -r .phase <<< "$T_OUT")"
t_eq 'unit dependency projected onto members' demo-run-unit-encoder "$(jq -r '."demo-run-unit-download".dependencies[0].id' "$BF_FIXTURE_DB")"
t_eq 'dependent also waits on a success-only marker' demo-run-pass-encoder "$(jq -r '."demo-run-unit-download".dependencies[1].id' "$BF_FIXTURE_DB")"
t_eq 'pass marker stays outside drained convoy' 0 "$(jq -r '[."demo-units".dependencies[]|select(.id=="demo-run-pass-encoder")]|length' "$BF_FIXTURE_DB")"
t_eq 'unit immutable base' "$rev" "$(jq -r '."demo-run-unit-encoder".metadata["bf.base_commit"]' "$BF_FIXTURE_DB")"
t_eq 'worktree for each unit' "$rev" "$(git -C "$base/$run/units/download" rev-parse HEAD)"
jq '."demo-run".metadata["bf.mode"]="automatic"' "$T_SCRATCH/original-db" > "$BF_FIXTURE_DB"
t_status 'automatic submission also waits for review' 0 submit 1
t_eq 'automatic review phase' reviewing "$(jq -r .phase <<< "$T_OUT")"
t_eq 'automatic has no approval gate or units' '' "$(jq -r '.["demo-approval"], .["demo-units"] | select(. != null)' "$BF_FIXTURE_DB")"
t_status 'passing automatic review starts the same implementation' 0 review_pass
t_eq 'actual workflow returned' demo-workflow "$(jq -r .workflow_id <<< "$T_OUT")"
t_eq 'actual unit convoy returned' demo-units "$(jq -r .convoy_id <<< "$T_OUT")"
t_status 'repeat automatic review gate is idempotent' 0 review_pass
t_done
