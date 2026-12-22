# Contract: the profile's final checks ([final_checks.NAME]). The reader
# validates them, the scout's tool check accepts a final check whose programs
# this host lacks, verification records one whose prerequisites fail as
# unavailable, and the final gate (lib/pipeline-final.rb) checks their
# prerequisites before anything runs or is pushed: a required check that
# cannot run halts the step for a person (exit 1, no retry), an advisory one
# is recorded as skipped, a required one that fails rejects the attempt. The
# run records every command the gate ran with its result (bf.verification),
# and the draft description says what each verified and what was left to
# Manual QA. gc is the fixture fake, the forge the recorded GitHub fake.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/profile.sh"
t_scratch
# Verification runs the commands as this city's gates do.
export BULLETFARM_CITY_DIR="$T_SCRATCH/verify-city"
mkdir -p "$BULLETFARM_CITY_DIR" && : > "$BULLETFARM_CITY_DIR/city.toml"
S="$T_SCRATCH"

# --- the profile reader ------------------------------------------------------
f="$S/profile.toml"
cat > "$f" <<'EOF'
schema = 1
languages = []
[surfaces]
all = ["**"]
[commands]
test = "./scripts/check"
[final_checks.integration]
command = "./scripts/integration"
requires = ["./scripts/runtime-ready", "./scripts/database-ready"]
verifies = "Database migrations and constraints"
[final_checks.contract]
command = "./scripts/contract"
advisory = true
reuse = true
EOF
t_status "final checks parse" 0 bf_profile_json "$f"
t_eq "normalized" '{"integration":{"command":"./scripts/integration","requires":["./scripts/runtime-ready","./scripts/database-ready"],"verifies":"Database migrations and constraints"},"contract":{"command":"./scripts/contract","advisory":true,"reuse":true}}' \
  "$(jq -c .final_checks <<< "$T_OUT")"
bad() {
  printf '%s\n' "$2" > "$f.bad"
  t_status "$1" 1 bf_profile_json "$f.bad"
  t_contains "$1: diagnostic" "$3" "$T_OUT"
}
head='schema = 1
languages = []
[surfaces]
all = ["**"]
[commands]'
bad "a final check needs a command" "$head
[final_checks.x]
verifies = \"Something\"" 'final_checks.x needs a command'
bad "advisory is a boolean" "$head
[final_checks.x]
command = \"true\"
advisory = \"yes\"" 'final_checks.x.advisory needs true or false'
bad "reuse is a boolean" "$head
[final_checks.x]
command = \"true\"
reuse = \"yes\"" 'final_checks.x.reuse needs true or false'
bad "prerequisites are a list of commands" "$head
[final_checks.x]
command = \"true\"
requires = \"ready\"" 'final_checks.x.requires needs a list of distinct prerequisite check commands'
bad "unknown final check key" "$head
[final_checks.x]
command = \"true\"
timeout = 5" 'unknown key final_checks.x.timeout'
bad "no bare final_checks table" "$head
[final_checks]" 'unknown table [final_checks]'

# --- the scout's tool check and verification --------------------------------
rig="$S/rig"
git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name Fixture && git -C "$rig" config user.email fixture@example.invalid
printf 'checks\n' > "$rig/CHECKS.md"
git -C "$rig" add CHECKS.md && git -C "$rig" commit -qm Seed || exit 1
cat > "$f" <<EOF
schema = 1
languages = []
[surfaces]
all = ["**"]
[commands]
test = "true"
[final_checks.integration]
command = "absent-runtime-client run tests"
requires = ['test -e "$S/runtime-ready"']
[final_checks.contract]
command = "echo contract >> '$S/contract.ran'"
EOF
receipt="$S/scout.json"
jq -n --arg path "$f" '{receipt: "bulletfarm/scout/v1", status: "done", profile_path: $path, left_out: [], evidence: {
  test: {source: "CHECKS.md", reason: "Documented", programs: ["true"]},
  "final_checks.integration": {source: "CHECKS.md", reason: "Documented", programs: ["absent-runtime-client"]},
  "final_checks.contract": {source: "CHECKS.md", reason: "Documented", programs: ["echo"]}}}' > "$receipt"
t_status "a final check's programs may be missing on this host" 0 bf_profile_check_tools "$f" "$rig" "$receipt"
jq 'del(.evidence["final_checks.contract"])' "$receipt" > "$receipt.next" && mv -f "$receipt.next" "$receipt"
t_status "evidence still covers every final check" 1 bf_profile_check_tools "$f" "$rig" "$receipt"
t_contains "names the coverage" 'scout evidence must cover exactly the draft commands' "$T_OUT"
report="$S/report.json"
t_status "an unavailable final check does not fail verification" 0 /bin/bash "$T_ROOT/lib/profile.sh" verify "$f" "$rig" "$report"
t_eq "recorded as unavailable with its reason" "unavailable/null/prerequisite \`test -e \"$S/runtime-ready\"\` failed (exit 1)" \
  "$(jq -r '.commands[] | select(.name == "final_checks.integration") | "\(.outcome)/\(.exit_code)/\(.reason)"' "$report")"
t_eq "an available one runs" passed "$(jq -r '.commands[] | select(.name == "final_checks.contract") | .outcome' "$report")"
t_eq "in profile order" 'test,final_checks.integration,final_checks.contract' "$(jq -r '[.commands[].name] | join(",")' "$report")"
touch "$S/runtime-ready"
t_status "once available, a failing final check fails verification" 1 /bin/bash "$T_ROOT/lib/profile.sh" verify "$f" "$rig" "$report"
t_contains "names it" 'final_checks.integration failed (exit 127): gates do not find absent-runtime-client on their PATH' "$(jq -r .failure "$report")"
rm -f "$S/runtime-ready"

# --- the final gate ----------------------------------------------------------
rig="$S/gate-rig"; city="$S/city"; base="$S/trees"; remote="$S/remote.git"; run=demo-run
export GIT_CONFIG_GLOBAL="$S/global.gitconfig" GIT_CONFIG_NOSYSTEM=1
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST BULLETFARM_RIG BULLETFARM_RIG_DIR \
  BULLETFARM_WORKTREE_BASE BULLETFARM_CITY_DIR GC_RIG GC_RIG_ROOT
export GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc" BF_FIXTURE_DB="$S/beads.json" GC_BEAD_ID=demo-solo
export BF_FORGE_RETRIES=0 BF_FORGE_SLEEP=true
mkdir -p "$S/bin" "$S/forge" "$S/responses"
cp -Rf "$T_ROOT/tests/fixtures/forge/github/." "$S/responses/"
cat > "$S/bin/gh" <<STUB
#!/bin/bash
export BF_FAKE_DIR="$S/responses" BF_FAKE_STATE="$S/forge"
exec "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "\$@"
STUB
chmod +x "$S/bin/gh"
export PATH="$S/bin:$PATH"

# A confirmed profile: a project check, a required integration check that
# needs a runtime and fails on demand, and an advisory contract check.
git init -q --bare "$remote" && git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name Fixture && git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/demo" "$rig/.bulletfarm" "$city/.gc/bulletfarm/profiles/demo"
echo 'A feature' > "$rig/specs/demo/source.md"
cat > "$rig/.bulletfarm/profile.toml" <<EOF
schema = 1
languages = []
[surfaces]
source = ["src/**"]
[commands]
test = "echo ran >> '$S/checks'"
[final_checks.integration]
command = "echo ran >> '$S/integration' && test ! -e '$S/integration-fails' && { test ! -e '$S/tool-missing' || absent-contract-tool; }"
requires = ['test -e "$S/runtime-ready"']
verifies = "Database migrations and constraints"
[final_checks.contract]
command = "echo ran >> '$S/contract'"
requires = ['test -e "$S/contract-ready"']
verifies = "The API contract"
advisory = true
EOF
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
git -C "$rig" add . && git -C "$rig" commit -qm Seed || exit 1
git -C "$rig" remote add origin "$remote" && git -C "$rig" push -q origin main || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
conf="$city/.gc/bulletfarm.conf"
git config --file "$conf" rig.demo.forge github
git config --file "$conf" rig.demo.repository example-org/widgets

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
  rm -f "$S/checks" "$S/integration" "$S/contract" "$S/forge/calls" "$S/forge"/body.*
}
gate() { ruby --disable-gems "$T_ROOT/lib/pipeline-final.rb" "$city" demo "$rig" "$base" "$run" solo "$receipt"; }
pushed() { git -C "$remote" rev-parse -q --verify "refs/heads/bulletfarm/run-$run" >/dev/null && echo yes || echo no; }
meta() { jq -r --arg id "$1" --arg k "$2" '.[$id].metadata[$k] // empty' "$BF_FIXTURE_DB"; }
ran() { [ -e "$S/$1" ] && echo yes || echo no; }
recorded() { meta demo-run bf.verification | jq -r "$1"; }

# The probe the preflight and the gate share.
t_status "probe" 0 /bin/bash "$T_ROOT/lib/profile.sh" final-checks probe "$city" demo "$tree"
t_eq "probe reports availability" 'final_checks.integration:false:false,final_checks.contract:false:true' \
  "$(jq -r '[.[] | "\(.name):\(.available):\(.advisory)"] | join(",")' <<< "$T_OUT")"
t_eq "probe runs no check" no "$(ran integration)"

# A required check this host cannot run: a setting to fix, found before any
# check runs or anything is pushed. The step halts with no retry, and the
# verified revision stays recorded for a publication-only resume.
reset_run
t_status "required final check unavailable is a hard failure" 1 gate
t_contains "names the check and its prerequisite" "final check setting: final_checks.integration cannot run on this host: prerequisite \`test -e \"$S/runtime-ready\"\` failed (exit 1)" "$T_OUT"
t_contains "names the advisory setting" 'set final_checks.integration.advisory = true in .bulletfarm/profile.toml' "$T_OUT"
t_contains "names preflight and resume" "bulletfarm preflight checks each final check's prerequisites the way this gate runs them" "$T_OUT"
t_contains "offers the publication-only resume" "bulletfarm resume $run: it publishes the verified revision" "$T_OUT"
t_eq "project checks did not run" no "$(ran checks)"
t_eq "final checks did not run" no/no "$(ran integration)/$(ran contract)"
t_eq "nothing was pushed" no "$(pushed)"
t_eq "attempt halted as a hard failure" hard/fail/true "$(meta demo-solo gc.failure_class)/$(meta demo-solo gc.outcome)/$(meta demo-solo bf.gate_halted)"
t_eq "the verified revision is recorded for resume" "$head" "$(meta demo-run bf.verified_head)"
t_eq "the run records both checks as skipped" 'final_checks.integration:skipped:false,final_checks.contract:skipped:true' \
  "$(recorded '[.commands[] | "\(.name):\(.result):\(.advisory)"] | join(",")')"
t_eq "with the revision" "$head" "$(recorded .head)"

# Available, but failing: the agent's work is rejected (exit 1, not halted),
# the advisory check this host cannot run is skipped.
touch "$S/runtime-ready" "$S/integration-fails"
reset_run
t_status "a failing required final check rejects the attempt" 1 gate
t_contains "names the failed check" 'final gate: final checks failed: final_checks.integration' "$T_OUT"
t_eq "not halted" '' "$(meta demo-solo bf.gate_halted)"
t_eq "project and final checks ran" yes/yes "$(ran checks)/$(ran integration)"
t_eq "the advisory one was skipped" no "$(ran contract)"
t_eq "nothing was pushed" no "$(pushed)"
t_eq "the run records each result" 'test:passed,final_checks.integration:failed:1,final_checks.contract:skipped' \
  "$(recorded '[.commands[] | "\(.name):\(.result)\(if .exit_code and .exit_code != 0 then ":\(.exit_code)" else "" end)"] | join(",")')"

# A check whose program gates do not find is a setting too: the step halts for
# a person, and the verified revision waits for a publication-only resume.
rm -f "$S/integration-fails"; touch "$S/tool-missing"
reset_run
t_status "a missing program stops the step" 1 gate
t_contains "names the check and the program" 'final gate: final_checks.integration needs absent-contract-tool, which gates do not find on their PATH' "$T_OUT"
t_contains "names the fix and the resume" "Continue the run with bulletfarm resume $run once gates find it" "$T_OUT"
t_eq "attempt halted as a hard failure" hard/fail/true "$(meta demo-solo gc.failure_class)/$(meta demo-solo gc.outcome)/$(meta demo-solo bf.gate_halted)"
t_eq "the verified revision is recorded for resume" "$head" "$(meta demo-run bf.verified_head)"
t_eq "nothing was pushed" no "$(pushed)"
rm -f "$S/tool-missing"

# Passing: published, the advisory check recorded as skipped and left to
# Manual QA in the draft description.
rm -f "$S/integration-fails"
reset_run
t_status "passing final checks publish" 0 gate
t_eq "branch pushed" yes "$(pushed)"
t_eq "the run records each result" 'test:passed,final_checks.integration:passed,final_checks.contract:skipped' \
  "$(recorded '[.commands[] | "\(.name):\(.result)"] | join(",")')"
t_contains "and why one was skipped" "prerequisite \`test -e \"$S/contract-ready\"\` failed (exit 1)" "$(recorded '.commands[2].reason')"
t_eq "what each final check verifies" 'Database migrations and constraints/The API contract' "$(recorded '[.commands[] | select(.final) | .verifies] | join("/")')"
body="$(cat "$S"/forge/body.*.json 2>/dev/null | jq -r '.body // empty')"
t_contains "the draft keeps the agent's description" 'Implemented.' "$body"
t_contains "the draft has a verification section" '## Verification' "$body"
t_contains "names the revision" "ran these commands on ${head:0:12}" "$body"
t_contains "lists the project check" "- Passed: \`test\`" "$body"
t_contains "lists what the final check verified" "- Passed: \`final_checks.integration\` — Database migrations and constraints" "$body"
t_contains "lists the skipped advisory check" "- Skipped: \`final_checks.contract\` — The API contract (\`echo ran >> '{tmp}" "$body"
t_contains "says what was left to Manual QA" 'Left to Manual QA: these final checks did not pass on this revision.' "$body"
t_contains "names it" "- \`final_checks.contract\` — The API contract" "$body"

# With every prerequisite available, every check runs and nothing is left over.
touch "$S/contract-ready"
git --git-dir "$remote" update-ref -d "refs/heads/bulletfarm/run-$run"
reset_run
t_status "all final checks available" 0 gate
t_eq "both ran, though the integration check passed on these files before" yes/yes "$(ran integration)/$(ran contract)"
t_eq "the project check that did is not run again" no "$(ran checks)"
t_contains "the run says so" 'not run again: it passed on the same files at' "$(recorded '.commands[0].reason')"
body="$(cat "$S"/forge/body.*.json 2>/dev/null | jq -r '.body // empty')"
t_not_contains "nothing left to Manual QA" 'Left to Manual QA' "$body"
t_contains "the draft says which result is an earlier gate's" ' (not run again: it passed on the same files at ' "$(grep '^- Passed: `test`' <<< "$body")"
t_done
