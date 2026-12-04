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
cp -f "$BF_FIXTURE_DB" "$T_SCRATCH/original-db"
design() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo design "$run" "$@" --json; }
jq '."demo-run".metadata |= (del(.["bf.spec_dir"]) | .["bf.phase"]="preparing")' "$T_SCRATCH/original-db" > "$BF_FIXTURE_DB"
t_status 'design state is readable before the run worktree is prepared' 0 design
t_eq 'partial dispatch exposes its current phase' preparing "$(jq -r .phase <<< "$T_OUT")"
cp -f "$T_SCRATCH/original-db" "$BF_FIXTURE_DB"
submit() { ruby --disable-gems "$T_ROOT/lib/design-flow.rb" submit "$city" demo "$rig" "$base" "$run" "$1"; }
approve() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo approve "$run" --json; }
sample="$(awk '/^```bulletfarm-plan$/ {take=1; next} take && /^```$/ {exit} take {print}' "$T_ROOT/docs/design.md")"
{
  printf '# Export records\n\n```bulletfarm-plan\n'
  jq '.schema=1 | .crew=(.units|length) | .units |= map(del(.role,.tester))' <<< "$sample"
  printf '```\n'
} > "$spec/design.md"
t_status 'cannot approve before submission' 1 approve
t_status 'stale planning generation cannot submit' 1 submit 0
t_status 'manual stops at human gate' 0 submit 1
t_eq 'waiting phase' awaiting_approval "$(jq -r .phase <<< "$T_OUT")"
t_status 'submission retry reuses same gate' 0 submit 1
send_back() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo send-back "$run" --note "$1" --json; }
t_status 'send-back needs an explanation' 1 send_back ' '
note='Handle input containing a newline.'
t_status 'send-back queues the Architect' 0 send_back "$note"
t_eq 'new generation' 2 "$(jq -r .plan_generation <<< "$T_OUT")"
t_eq 'note is passed precisely' "$note" "$(jq -r '."demo-run-plan-2".metadata["bf.replan_note"]' "$BF_FIXTURE_DB")"
t_eq 'same spec folder' "$spec" "$(jq -r '."demo-run-plan-2".metadata["bf.spec_dir"]' "$BF_FIXTURE_DB")"
t_status 'duplicate send-back reuses assignment' 0 send_back "$note"
t_status 'previous assignment cannot approve a replan' 1 submit 1
t_status 'reviewer waits for the revised design' 1 approve
t_status 'current assignment submits revision' 0 submit 2
cp -f "$spec/design.md" "$T_SCRATCH/valid"
printf 'Broken design.\n' > "$spec/design.md"
t_status 'reject invalid operator edit' 1 approve
t_eq 'gate remains open' open "$(jq -r '."demo-approval".status' "$BF_FIXTURE_DB")"
sed '1s/.*/# Edited design/' "$T_SCRATCH/valid" > "$spec/design.md"
touch "$tree/unrelated"
git -C "$tree" add unrelated
t_status 'read the current design' 0 design
digest="$(jq -r .sha256 <<< "$T_OUT")"
t_status 'conflicting edit preserved' 1 design --file "$T_SCRATCH/valid" --if-sha256 "$(printf '%064d' 0)"
t_status 'replace the reviewed revision' 0 design --file "$spec/design.md" --if-sha256 "$digest"
t_status 'refuse unseen revision on guarded approval' 1 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo approve "$run" --if-sha256 "$(printf '%064d' 0)" --json
t_status 'approve edited plan' 0 approve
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
t_status 'automatic submission starts the same implementation' 0 submit 1
t_eq 'automatic has no approval gate' null "$(jq -r '.["demo-approval"]' "$BF_FIXTURE_DB")"
t_eq 'actual workflow returned' demo-workflow "$(jq -r .workflow_id <<< "$T_OUT")"
t_eq 'actual unit convoy returned' demo-units "$(jq -r .convoy_id <<< "$T_OUT")"
t_status 'repeat automatic handoff is idempotent' 0 submit 1
t_done
