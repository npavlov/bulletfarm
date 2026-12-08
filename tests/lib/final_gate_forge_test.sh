# Contract: lib/pipeline-final.rb resolves the forge from the run, then the
# rig's settings, and checks it before the project checks and the push. A
# configuration error is a hard failure (exit 1, the attempt marked so gc
# fails the step once); a forge or network error stays temporary (exit 75).
# gc is the fixture fake, the forge the recorded GitHub fake, the remote a
# local bare repository, so the rig's origin names no forge at all.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
rig="$S/rig"; city="$S/city"; base="$S/trees"; remote="$S/remote.git"; run=demo-run
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST BULLETFARM_RIG BULLETFARM_RIG_DIR \
  BULLETFARM_WORKTREE_BASE GC_RIG GC_RIG_ROOT
export GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc" BF_FIXTURE_DB="$S/beads.json" GC_BEAD_ID=demo-solo
export BF_FORGE_RETRIES=0 BF_FORGE_SLEEP=true

# Forge: the recorded GitHub responses plus a gateway failure on opening the draft.
mkdir -p "$S/bin" "$S/forge" "$S/responses"
cp -Rf "$T_ROOT/tests/fixtures/forge/github/." "$S/responses/"
printf '@gateway POST repos/example-org/widgets/pulls bad-gateway.http\n' >> "$S/responses/routes"
cat > "$S/bin/gh" <<STUB
#!/bin/bash
export BF_FAKE_DIR="$S/responses" BF_FAKE_STATE="$S/forge"
exec "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "\$@"
STUB
chmod +x "$S/bin/gh"
export PATH="$S/bin:$PATH"

# The rig, its local origin and a confirmed profile whose check leaves a trace.
git init -q --bare "$remote" && git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name Fixture && git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/demo" "$rig/.bulletfarm" "$city/.gc/bulletfarm/profiles/demo"
echo 'A feature' > "$rig/specs/demo/source.md"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["src/**"]\n[commands]\ntest="echo ran >> %s/checks"\n' "$S" > "$rig/.bulletfarm/profile.toml"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
git -C "$rig" add . && git -C "$rig" commit -qm Seed || exit 1
git -C "$rig" remote add origin "$remote" && git -C "$rig" push -q origin main || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
conf="$city/.gc/bulletfarm.conf"

# The run's worktree with Solo's commit, and Solo's receipt.
tree="$(/bin/bash -c '. "$1/lib/worktree.sh"; bf_worktree_run "$2" "$3" "$4" main "$5"' _ "$T_ROOT" "$rig" "$base" "$run" "$start")" || exit 1
mkdir -p "$tree/src" && echo 'value' > "$tree/src/value.txt"
git -C "$tree" add . && git -C "$tree" commit -qm Implement || exit 1
head="$(git -C "$tree" rev-parse HEAD)"
mkdir -p "$S/receipts"
receipt="$S/receipts/demo-solo.json"
jq -n --arg tree "$tree" --arg head "$head" '{worktree: $tree, branch: "bulletfarm/run-demo-run",
  commits: [{sha: $head}], summary: "Implemented.", acceptance: [{criterion: "Value exists", evidence: "src/value.txt"}]}' > "$receipt"

reset_run() {
  jq -n --arg start "$start" '{
    "demo-run": {id: "demo-run", title: "Feature: demo", status: "open", issue_type: "convoy", metadata: {
      "bf.flow": "direct", "bf.rig": "demo", "bf.mode": "manual", "bf.phase": "implementing", "bf.spec_dir": "specs/demo",
      "bf.target": "main", "bf.start_commit": $start, "bf.implementation_base": $start, "bf.tester": "false"}},
    "demo-solo": {id: "demo-solo", status: "closed", metadata: {"bf.run_id": "demo-run", "bf.role": "solo", "gc.attempt": "1"}}}' > "$BF_FIXTURE_DB"
  rm -f "$S/checks" "$S/forge/calls"
}
gate() { ruby --disable-gems "$T_ROOT/lib/pipeline-final.rb" "$city" demo "$rig" "$base" "$run" solo "$receipt"; }
pushed() { git -C "$remote" rev-parse -q --verify "refs/heads/bulletfarm/run-$run" >/dev/null && echo yes || echo no; }
meta() { jq -r --arg id "$1" --arg k "$2" '.[$id].metadata[$k] // empty' "$BF_FIXTURE_DB"; }

# A rig with a local origin and no repository setting: refused before anything runs.
git config --file "$conf" rig.demo.forge github
reset_run
t_status 'missing repository is a hard failure' 1 gate
t_contains 'names the setting to fix' "set rig.demo.repository to owner/name (GitHub) or group[/subgroup]/project (GitLab) in $conf" "$T_OUT"
t_contains 'says no retry follows' 'will not be retried' "$T_OUT"
t_eq 'nothing was pushed' no "$(pushed)"
t_eq 'project checks did not run' no "$([ -e "$S/checks" ] && echo yes || echo no)"
t_eq 'no forge call' no "$([ -e "$S/forge/calls" ] && echo yes || echo no)"
t_eq 'attempt marked a hard failure' hard/fail/true "$(meta demo-solo gc.failure_class)/$(meta demo-solo gc.outcome)/$(meta demo-solo bf.gate_halted)"
t_contains 'failure reason names the setting' 'rig.demo.repository' "$(meta demo-solo gc.failure_reason)"
t_eq 'run stays open' open "$(jq -r '."demo-run".status' "$BF_FIXTURE_DB")"

# Unknown forge host value: the same hard failure, naming the host setting.
git config --file "$conf" rig.demo.repository example-org/widgets
git config --file "$conf" rig.demo.host 'https://fixture.invalid/'
reset_run
t_status 'malformed host is a hard failure' 1 gate
t_contains 'names the host setting' 'rig.demo.host must be a host name' "$T_OUT"
t_eq 'still nothing pushed' no "$(pushed)"

# A forge error while opening the draft is temporary: no hard mark, exit 75.
git config --file "$conf" rig.demo.host fixture.invalid
reset_run
export BF_FAKE_SCENARIO=gateway
t_status 'gateway error stays an infrastructure failure' 75 gate
unset BF_FAKE_SCENARIO
t_contains 'reports the forge error' 'final gate unavailable' "$T_OUT"
t_eq 'checks ran before the push' ran "$(cat "$S/checks")"
t_eq 'transient error is not a hard failure' '' "$(meta demo-solo gc.failure_class)"

# The repository from the rig's settings publishes the draft.
reset_run
t_status 'repository from settings publishes' 0 gate
t_eq 'branch pushed' yes "$(pushed)"
t_contains 'draft opened on the configured repository' 'POST repos/example-org/widgets/pulls' "$(cat "$S/forge/calls")"
t_eq 'run closed as a draft' closed/draft "$(jq -r '."demo-run".status' "$BF_FIXTURE_DB")/$(meta demo-run bf.phase)"

# A run that recorded its forge at dispatch keeps it over later settings.
git config --file "$conf" rig.demo.repository example-org/other
reset_run
jq '."demo-run".metadata += {"bf.forge": "github", "bf.forge_repo": "example-org/widgets", "bf.forge_host": "fixture.invalid"}' \
  "$BF_FIXTURE_DB" > "$S/db" && mv -f "$S/db" "$BF_FIXTURE_DB"
t_status 'recorded forge wins' 0 gate
t_not_contains 'settings repository unused' 'example-org/other' "$(cat "$S/forge/calls")"
t_done
