. "$(dirname "$0")/../helpers.sh"
t_scratch
rig="$T_SCRATCH/rig"; city="$T_SCRATCH/city"; base="$T_SCRATCH/trees"; remote="$T_SCRATCH/remote"
export BULLETFARM_CITY_DIR="$city" BULLETFARM_RIG=demo BULLETFARM_RIG_DIR="$rig" BULLETFARM_WORKTREE_BASE="$base"
export GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc" BF_FIXTURE_DB="$T_SCRATCH/beads.json"
mkdir -p "$rig/specs/demo" "$city/.gc/bulletfarm/profiles/demo" "$rig/.bulletfarm"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
git init -q --bare "$remote" && git init -q "$rig" || exit 1
echo 'A feature' > "$rig/specs/demo/source.md"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["src/**"]\n[commands]\n' > "$rig/.bulletfarm/profile.toml"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
printf '# Design\n\nImplement.\n\n```bulletfarm-plan\n%s\n```\n' '{"schema":1,"crew":1,"token_budget":100,"not_needed":[],"units":[{"id":"io","title":"Read input","surface":["src/io"],"acceptance":["Read a value"],"needs":[]}]}' > "$rig/specs/demo/design.md"
digest="$(shasum -a 256 "$rig/specs/demo/design.md" | cut -d' ' -f1)"
git -C "$rig" add . && git -C "$rig" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm Published || exit 1
sha="$(git -C "$rig" rev-parse HEAD)"
git -C "$rig" remote add origin "$remote" && git -C "$rig" push -q origin HEAD:refs/heads/bulletfarm/run-demo-run || exit 1
reset_source() {
  jq -n --arg head "$sha" --arg flow "$1" --arg digest "$digest" '{"demo-run":{id:"demo-run",status:"closed",issue_type:"convoy",metadata:{"bf.flow":$flow,"bf.mode":"manual","bf.phase":"draft","bf.rig":"demo","bf.spec_dir":"specs/demo","bf.plan_generation":"1","bf.tester":"true","bf.published_head":$head,"bf.pr_url":"https://example.invalid/pr/7","bf.pr_number":7,"bf.design_sha256":$digest,"bf.design_commit":$head,"bf.max_hands":"2"}}}' > "$BF_FIXTURE_DB"
}
act() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo rework demo-run "$@" --json; }
reset_source full
t_status 'blank note rejected before reopening' 1 act --note '   '
t_status 'unknown unit rejected' 1 act --note 'Fix' --unit unknown
t_eq 'unchanged convoy after rejected request' closed "$(jq -r '."demo-run".status' "$BF_FIXTURE_DB")"
t_status 'replan formerly cleaned full run from the published revision' 0 act --note 'Explain expected behavior'
t_eq 'replan submits fresh Architect generation' planning/2 "$(jq -r '.phase+"/"+(.plan_generation|tostring)' <<< "$T_OUT")"
t_eq 'new Architect receives note' 'Explain expected behavior' "$(jq -r '."demo-run-plan-2".metadata["bf.replan_note"]' "$BF_FIXTURE_DB")"
t_status 'unrelated overlapping rework rejected' 1 act --note 'Different'
reset_source direct
t_status 'direct flow has no selectable units' 1 act --note 'Fix direct' --unit io
t_status 'direct run reuses published branch and fresh Solo assignment' 0 act --note 'Fix direct'
t_status 'new direct assignment exists' 0 jq -e '."demo-run-direct-rw-1".metadata["bf.run_id"]=="demo-run"' "$BF_FIXTURE_DB"
t_status 'same direct request is idempotent' 0 act --note 'Fix direct'
t_eq 'run worktree still pins original commit' "$sha" "$(git -C "$base/demo-run/run" rev-parse HEAD)"
reset_source full
echo 'local operator edits' > "$base/demo-run/run/uncommitted"
t_status 'operator edits preserved' 1 act --note 'Fix'
t_eq 'operator file remains' 'local operator edits' "$(cat "$base/demo-run/run/uncommitted")"
t_done
