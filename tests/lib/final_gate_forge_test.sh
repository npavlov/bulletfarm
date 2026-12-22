# Contract: lib/pipeline-final.rb resolves the forge from the run, then the
# rig's settings, and checks it before the project checks and the push. A
# configuration error is a hard failure (exit 1, the attempt marked so gc
# fails the step once); so is a push origin refuses for its credentials, a
# forge that refuses the CLI's login, and an unsafe forge env file. The push
# carries the forge CLI's configuration and the city's forge tokens. A forge
# or network error stays temporary (exit 75).
# gc is the fixture fake, the forge the recorded GitHub fake, the remote a
# local bare repository, so the rig's origin names no forge at all.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
rig="$S/rig"; city="$S/city"; base="$S/trees"; remote="$S/remote.git"; run=demo-run
# The operator's own git configuration (helpers, URL rewrites) stays out.
export GIT_CONFIG_GLOBAL="$S/global.gitconfig" GIT_CONFIG_NOSYSTEM=1
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST BULLETFARM_RIG BULLETFARM_RIG_DIR \
  BULLETFARM_WORKTREE_BASE GC_RIG GC_RIG_ROOT
export GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc" BF_FIXTURE_DB="$S/beads.json" GC_BEAD_ID=demo-solo
export BF_FORGE_RETRIES=0 BF_FORGE_SLEEP=true

# Forge: the recorded GitHub responses plus a gateway failure on opening the draft.
mkdir -p "$S/bin" "$S/forge" "$S/responses"
cp -Rf "$T_ROOT/tests/fixtures/forge/github/." "$S/responses/"
printf '@gateway POST repos/example-org/widgets/pulls bad-gateway.http\n' >> "$S/responses/routes"
printf '@unauthorized POST repos/example-org/widgets/pulls auth.http\n' >> "$S/responses/routes"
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
  rm -rf "$city/.gc/bulletfarm/check-results" # each case is a run of its own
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

# Origin refuses the push's credentials, as it did for a gate gc ran with
# HOME set to the city: a hard failure that names the cause and the fix, after
# the role gate recorded the verified revision. The push carries the forge
# CLI's recorded configuration and the city's forge tokens for the rig's
# credential helper. The push URL is https, its transport a fake that git
# runs from GIT_EXEC_PATH.
mkdir -p "$S/exec"
cat > "$S/exec/git-remote-https" <<EOF
#!/bin/sh
printf 'prompt=%s config=%s token=%s\n' "\$GIT_TERMINAL_PROMPT" "\${GH_CONFIG_DIR:-none}" "\${GH_TOKEN:-none}" > "$S/push.env"
printf '%b' "\$FAKE_PUSH_ERROR" >&2
exit 128
EOF
chmod +x "$S/exec/git-remote-https"
git -C "$rig" config remote.origin.pushurl https://fixture.invalid/example-org/widgets.git
git --git-dir "$remote" update-ref -d "refs/heads/bulletfarm/run-$run"  # pushed by the gateway case
git config --file "$conf" rig.demo.forgeConfigDir "$S/operator-gh"
printf 'GH_TOKEN=file-token\n' > "$city/.gc/bulletfarm/forge.env" && chmod 600 "$city/.gc/bulletfarm/forge.env"
push_gate() { GIT_EXEC_PATH="$S/exec" FAKE_PUSH_ERROR="$1" gate; }
reset_run
t_status 'refused push authentication is a hard failure' 1 push_gate \
  "remote: Invalid username or token. Password authentication is not supported for Git operations.\nfatal: Authentication failed for 'https://fixture.invalid/example-org/widgets.git/'\n"
t_contains 'names the authentication refusal' "git push authentication: origin refused the rig's git credentials (remote: Invalid username or token." "$T_OUT"
t_contains 'says no retry follows' 'will not be retried' "$T_OUT"
t_contains 'names the cause' "Gas City runs this gate with HOME set to the city and no terminal" "$T_OUT"
t_contains 'names where credentials come from' "rig.<name>.forgeConfigDir or a token in $city/.gc/bulletfarm/forge.env" "$T_OUT"
t_contains 'names preflight' 'bulletfarm preflight checks the forge login and the push the way this gate runs them' "$T_OUT"
t_contains 'offers the publication-only resume' "bulletfarm resume $run: it publishes the verified revision and no agent works again" "$T_OUT"
t_eq 'the push had no prompt, and the forge credentials' "prompt=0 config=$S/operator-gh token=file-token" "$(cat "$S/push.env")"
t_not_contains 'the token never reaches the output' 'file-token' "$T_OUT"
t_eq 'nothing was pushed' no "$(pushed)"
t_eq 'the checks ran before the push' ran "$(cat "$S/checks")"
t_not_contains 'no draft was opened' 'POST repos/example-org/widgets/pulls' "$(cat "$S/forge/calls" 2>/dev/null)"
t_eq 'attempt halted as a hard failure' hard/fail/true "$(meta demo-solo gc.failure_class)/$(meta demo-solo gc.outcome)/$(meta demo-solo bf.gate_halted)"
t_contains 'failure reason names git authentication' 'git push authentication' "$(meta demo-solo gc.failure_reason)"
t_eq 'the verified revision is recorded for resume' "$head" "$(meta demo-run bf.verified_head)"
t_eq 'run stays open' open "$(jq -r '."demo-run".status' "$BF_FIXTURE_DB")"

# An unsafe forge env file is a setting to fix: halted, nothing pushed.
chmod 644 "$city/.gc/bulletfarm/forge.env"
reset_run
t_status 'a forge env file others can read is a hard failure' 1 push_gate 'unused'
t_contains 'names the file and the fix' "chmod 600 '$city/.gc/bulletfarm/forge.env'" "$T_OUT"
t_eq 'halted' hard/true "$(meta demo-solo gc.failure_class)/$(meta demo-solo bf.gate_halted)"
rm -f "$city/.gc/bulletfarm/forge.env"
git config --file "$conf" --unset rig.demo.forgeConfigDir

# Any other push failure may pass on a later attempt: exit 75, no halt.
reset_run
t_status 'an unreachable origin stays an infrastructure failure' 75 push_gate \
  "fatal: unable to access 'https://fixture.invalid/example-org/widgets.git/': Could not resolve host: fixture.invalid\n"
t_contains 'reports the push failure' 'final gate unavailable: git push to origin failed (128): fatal: unable to access' "$T_OUT"
t_eq 'not a hard failure' '' "$(meta demo-solo gc.failure_class)"
git -C "$rig" config --unset remote.origin.pushurl

# The forge refuses the CLI's credentials while opening the draft: also a
# hard failure, with the same publication-only resume.
reset_run
export BF_FAKE_SCENARIO=unauthorized
t_status 'a refused forge login is a hard failure' 1 gate
unset BF_FAKE_SCENARIO
t_contains 'names forge authentication' 'final gate: forge authentication: ' "$T_OUT"
t_contains 'offers the publication-only resume again' "bulletfarm resume $run: it publishes the verified revision" "$T_OUT"
t_eq 'halted' hard/true "$(meta demo-solo gc.failure_class)/$(meta demo-solo bf.gate_halted)"
git --git-dir "$remote" update-ref -d "refs/heads/bulletfarm/run-$run"

# The gate as gc runs it waits out a short outage, without using the attempt:
# origin is away when it pushes, the forge's answer to the new draft is lost
# (502, and the repeat finds the draft that was opened), and the store refuses
# a connection once. The checks run once, and the draft is opened once.
cat >> "$S/responses/routes" <<'ROUTES'
@outage POST repos/example-org/widgets/pulls bad-gateway.http pr-exists.http
@outage GET repos/example-org/widgets/pulls?state=open&head=example-org%3Abulletfarm%2Frun-demo-run bad-gateway.http pr-list-existing.http
ROUTES
cat > "$S/flaky-gc" <<EOF
#!/bin/bash
case " \$* " in *' bd update demo-run '*verified_head=?*)
  [ -e "$S/store-failed" ] || { : > "$S/store-failed"; echo 'dial tcp 127.0.0.1:3307: connect: connection refused' >&2; exit 1; } ;;
esac
exec "$T_ROOT/tests/fixtures/pipeline/gc" "\$@"
EOF
chmod +x "$S/flaky-gc"
whole_gate() {
  GC_BIN="$S/flaky-gc" BF_GATE_PAUSE=0.2 ruby --disable-gems "$T_ROOT/lib/gate-output.rb" "$city" demo solo "$run" \
    ruby --disable-gems "$T_ROOT/lib/pipeline-final.rb" "$city" demo "$rig" "$base" "$run" solo "$receipt"
}
evidence() { jq -r --arg k "$1" '."demo-solo-gate".metadata[$k]' "$BF_FIXTURE_DB"; }
reset_run
# A step control with the formula's timeout, as gc cooks it.
jq '."demo-solo".metadata += {"gc.root_bead_id":"demo-root","gc.step_id":"solo","gc.logical_bead_id":"demo-control"}
  | ."demo-control" = {id:"demo-control",status:"open",metadata:{"gc.check_timeout":"30m"}}' "$BF_FIXTURE_DB" > "$S/db" && mv -f "$S/db" "$BF_FIXTURE_DB"
mv "$remote" "$remote.away"
( for _ in $(seq 200); do
    grep -q '"forge"' "$city"/.gc/bulletfarm/gate-waits/*.json 2>/dev/null && { cp -f "$city"/.gc/bulletfarm/gate-waits/*.json "$S/waiting"; break; }
    sleep 0.05
  done
  mv "$remote.away" "$remote" ) &
export BF_FAKE_SCENARIO=outage
t_status 'an outage of the store, origin and the forge is waited out' 0 whole_gate
unset BF_FAKE_SCENARIO
wait
t_eq 'the checks ran once' ran "$(cat "$S/checks")"
t_eq 'the run is published' closed/draft "$(jq -r '."demo-run".status' "$BF_FIXTURE_DB")/$(meta demo-run bf.phase)"
t_eq 'as the draft the forge had opened' https://github.com/example-org/widgets/pull/7 "$(meta demo-run bf.pr_url)"
t_status 'the operator could see it wait for the forge' 0 jq -e '.run=="demo-run" and .step=="solo" and (.waiting.reason|contains("git push to origin failed"))' "$S/waiting"
t_eq 'nothing waits any more' '' "$(ls "$city/.gc/bulletfarm/gate-waits")"
t_eq 'the attempt records a pass and that it waited' '0 yes' "$(evidence bf.gate_exit) $([ "$(evidence bf.gate_infra_retries)" -ge 4 ] && echo yes || evidence bf.gate_infra_retries)"
t_contains 'in words' 's for the forge' "$(evidence bf.gate_stderr)"
git --git-dir "$remote" update-ref -d "refs/heads/bulletfarm/run-$run"

# A commit origin rejects is not an outage: no waiting.
printf '#!/bin/sh\nexit 1\n' > "$remote/hooks/pre-receive" && chmod +x "$remote/hooks/pre-receive"
reset_run
jq '."demo-solo".metadata += {"gc.root_bead_id":"demo-root","gc.step_id":"solo"}' "$BF_FIXTURE_DB" > "$S/db" && mv -f "$S/db" "$BF_FIXTURE_DB"
t_status 'a rejected push ends the gate' 75 whole_gate
t_contains 'and says so' 'origin rejected the push: ! [remote rejected]' "$(evidence bf.gate_stderr)"
t_eq 'without a repeat' 0 "$(evidence bf.gate_infra_retries)"
rm -f "$remote/hooks/pre-receive"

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
