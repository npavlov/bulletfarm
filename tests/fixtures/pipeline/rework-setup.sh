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
plan='{"schema":1,"crew":1,"token_budget":100,"not_needed":[],"units":[{"id":"io","title":"Read input","surface":["src/io"],"acceptance":["Read a value"],"needs":[]}]}'
if [ "${BF_TEST_REWORK_POLICY:-}" = specialists ]; then
  plan="$(jq '.schema=2 | del(.crew) | .units[0] += {role:"fullstack",tester:false} |
    .units += [{id:"view",title:"Show input",surface:["src/view"],acceptance:["Display a value"],needs:["io"],role:"frontend",tester:true},
      {id:"protect",title:"Validate input",surface:["src/protect"],acceptance:["Accept valid input"],"security_acceptance":["Reject malformed untrusted input"],needs:["io"],role:"security",tester:false}]' <<< "$plan")"
fi
printf '# Design\n\nImplement.\n\n```bulletfarm-plan\n%s\n```\n' "$plan" > "$rig/specs/demo/design.md"
digest="$(shasum -a 256 "$rig/specs/demo/design.md" | cut -d' ' -f1)"
git -C "$rig" add . && git -C "$rig" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm Published || exit 1
sha="$(git -C "$rig" rev-parse HEAD)"
git -C "$rig" remote add origin "$remote" && git -C "$rig" push -q origin HEAD:refs/heads/bulletfarm/run-demo-run || exit 1
reset_source() {
  jq -n --arg head "$sha" --arg flow "$1" --arg digest "$digest" '{"demo-run":{id:"demo-run",status:"closed",issue_type:"convoy",metadata:{"bf.flow":$flow,"bf.mode":"manual","bf.phase":"draft","bf.rig":"demo","bf.spec_dir":"specs/demo","bf.plan_generation":"1","bf.tester":"true","bf.published_head":$head,"bf.pr_url":"https://github.com/example-org/widgets/pull/7","bf.target":"main","bf.forge":"github","bf.forge_host":"github.com","bf.forge_repo":"example-org/widgets","bf.pr_number":7,"bf.design_sha256":$digest,"bf.design_reviewed_sha256":$digest,"bf.review_design_sha256":$digest,"bf.design_commit":$head,"bf.max_hands":"2"}}}' > "$BF_FIXTURE_DB"
  if [ "${BF_TEST_REWORK_POLICY:-}" = specialists ]; then
    jq '."demo-run".metadata |= (del(.["bf.max_hands"], .["bf.tester"]) | .["bf.crew_policy"]="specialists")' "$BF_FIXTURE_DB" > "$BF_FIXTURE_DB.tmp" && mv -f "$BF_FIXTURE_DB.tmp" "$BF_FIXTURE_DB"
  fi
}
