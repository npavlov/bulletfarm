# Opt in to the real gc/bd integration: what happens after a step fails. The
# direct flow and the tested unit start no further agent, the run names the
# step that failed, and resume continues from it. The forge is away when the
# draft is published, which costs no attempt. Only a local bare remote and the
# offline forge are used, and the test plays the agents.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then
  printf '  skipped live gc fixture (BF_TEST_PIPELINE_LIVE=1 to run)\n'
  t_done
fi
t_scratch
s="$T_SCRATCH"; city="$s/city"; rig="$s/rig"; remote="$s/remote.git"; run=""
t_claude_trusts "$s/claude-config" "$rig"
export GC_HOME="$s/gc-home" BULLETFARM_WORKTREE_BASE="$s/worktrees"
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST
mkdir -p "$GC_HOME" "$s/bin" "$s/forge" "$s/responses"
# Never the host's own supervisor: an address nothing listens on.
printf '[supervisor]\nport = %s\n' "$(ruby --disable-gems -rsocket -e 'TCPServer.open("127.0.0.1", 0) { |t| puts t.addr[1] }')" > "$GC_HOME/supervisor.toml"
git init --bare -q "$remote" && git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name Fixture && git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/report" "$rig/src" "$rig/.bulletfarm"
echo 'Report a value.' > "$rig/specs/report/source.md"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["src/**"]\n[commands]\ntest="test -f src/value"\n' > "$rig/.bulletfarm/profile.toml"
git -C "$rig" add . && git -C "$rig" commit -qm Seed && git -C "$rig" remote add origin "$remote" && git -C "$rig" push -qu origin main || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
cp -Rf "$T_ROOT/tests/fixtures/forge/github/." "$s/responses/"
cat > "$s/bin/gh" <<STUB
#!/bin/bash
[ "\$1" != auth ] || exit 0
export BF_FAKE_DIR="$s/responses" BF_FAKE_STATE="$s/forge"
exec "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "\$@"
STUB
# The forge fails longer than lib/forge.sh repeats a request by itself.
grep -v '^POST repos/example-org/widgets/pulls ' "$T_ROOT/tests/fixtures/forge/github/routes" > "$s/responses/routes"
echo 'POST repos/example-org/widgets/pulls bad-gateway.http bad-gateway.http bad-gateway.http bad-gateway.http bad-gateway.http pr-created.http' >> "$s/responses/routes"
printf '#!/bin/bash\n[ "$*" = "auth status" ]\n' > "$s/bin/claude"
chmod +x "$s/bin/gh" "$s/bin/claude"
t_build_control_center || exit 1
ln -s "$BULLETFARM_CC_BIN" "$s/bin/bulletfarm-cc"
# gc puts bd's directory first on a gate's PATH: it must be the fakes'.
ln -s "$(command -v bd)" "$s/bin/bd"
export PATH="$s/bin:$PATH" BULLETFARM_FORGE=github BULLETFARM_FORGE_REPO=example-org/widgets BULLETFARM_FORGE_HOST=fixture.invalid
"$T_ROOT/city/create.sh" --city "$city" --rig-name fixture --rig-path "$rig" --default-branch main > "$s/create.log" 2>&1 || { cat "$s/create.log"; exit 1; }
trap 'if [ "${BASH_SUBSHELL:-0}" = 0 ]; then t_stop_city "$city" "$rig"; t_cleanup; fi' EXIT
mkdir -p "$city/.gc/bulletfarm/profiles/fixture"
pin="$(shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1)"
echo "$pin" > "$city/.gc/bulletfarm/profiles/fixture/confirmed.sha256"
engine() { gc --city "$city" --rig fixture "$@"; }
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig fixture "$@"; }
field() { engine bd show "$run" --json | jq -r ".[0]$1"; }
# Run gc's own controls until an agent step is ready, and print its id, or
# until the run's current workflow has closed.
drive() {
  local i rows ids id root step
  for ((i=0; i<120; i++)); do
    root="$(field '.metadata["bf.build_workflow"]' 2>/dev/null)"
    [ "$(engine bd show "$root" --json 2>/dev/null | jq -r '.[0].status')" != closed ] || return 0
    rows="$(engine bd ready --limit 0 --json 2>/dev/null)" || return 1
    step="$(jq -r '[.[] | select((.metadata["gc.routed_to"] // "") | (endswith("bulletfarm.solo") or endswith("bulletfarm.tester"))) | .id][0] // empty' <<< "$rows")"
    if [ -n "$step" ]; then printf '%s' "$step"; return 0; fi
    ids="$(jq -r '.[] | select(((.metadata["gc.routed_to"] // "") | endswith("core.control-dispatcher")) and (.metadata["gc.kind"] | IN("ralph","workflow-finalize","check","scope-check"))) | .id' <<< "$rows")"
    for id in $ids; do engine convoy control "$id" >/dev/null 2>&1 || true; done
    sleep 0.2
  done
  return 1
}
driven() { t_status "$1" 0 drive; step="$T_OUT"; }

of() { engine bd show "$step" --json | jq -r ".[0].metadata[\"$1\"] // \"-\""; }
# receipt ROLE SCHEMA JQ-FIELDS — the agent of $step ends its turn.
receipt() {
  local file; file="$(of bf.receipt_dir)"; [ "$file" != - ] || file="$city/.gc/bulletfarm/receipts/$run"
  file="$file/$step.json"
  jq -n --arg run "$run" --arg bead "$step" --argjson attempt "$(of gc.attempt)" --arg tree "$tree" --arg branch "bulletfarm/run-$run" --arg role "$1" --arg schema "$2" \
    --arg head "$(git -C "$tree" rev-parse HEAD)" "{receipt:\$schema, role:\$role, run_id:\$run, bead_id:\$bead, attempt:\$attempt, summary:\"Fixture.\"} + $3" > "$file"
  /bin/bash "$T_ROOT/lib/receipt.sh" finish "$city" fixture "${4:-$1}" "$file" "$run" "$step" "$(of gc.attempt)"
}
failure() { bf show "$run" --progress-only --json | jq -r '.nextAction | "\(.failure.step | split(".")[-1]): \(.failure.error) -> \(.resume.resumeStep)"'; }

t_status 'dispatch a tested direct run that may ask' 0 bf dispatch specs/report --flow direct --questions ask --json
run="$(jq -r .run_id <<< "$T_OUT")"
tree="$BULLETFARM_WORKTREE_BASE/$run/run"
driven 'Solo is asked for questions'
t_eq 'first' clarify "$(of bf.action)"
t_status 'the clarify step is blocked' 0 receipt solo bulletfarm/clarify/v1 "{status:\"blocked\", spec_dir:\"$tree/specs/report\", questions:[], blocked_reason:\"The spec is empty.\"}" clarify
driven 'the workflow ends'
t_eq 'without starting Solo' '' "$step"
t_eq 'the run names the step' 'clarify: The spec is empty. -> solo' "$(failure)"

t_status 'resume after the blocked clarify step' 0 bf resume "$run" --json
driven 'Solo implements'
t_eq 'the spec' solo "$(of gc.step_id)"
t_status 'Solo is blocked' 0 receipt solo bulletfarm/solo/v1 '{status:"blocked", worktree:$tree, branch:$branch, blocked_reason:"No credentials."}'
driven 'the workflow ends again'
t_eq 'without starting the Tester' '' "$step"
t_eq 'and names Solo, not the skipped test' 'solo: No credentials. -> solo' "$(failure)"

t_status 'resume Solo' 0 bf resume "$run" --json
driven 'Solo implements again'
mkdir -p "$tree/src" && echo ours > "$tree/src/value" && git -C "$tree" add . && git -C "$tree" commit -qm Implement || exit 1
t_status 'Solo is done' 0 receipt solo bulletfarm/solo/v1 '{status:"done", worktree:$tree, branch:$branch, commits:[{sha:$head,subject:"Implement"}],
  files:[{path:"src/value",status:"added"}], commands:[{name:"test",command:"test -f src/value",exit_code:0}],
  acceptance:[{criterion:"Report a value.",met:true,evidence:"src/value",commands:["test"],test_ids:["value"]}]}'
driven 'a passed Solo releases the Tester'
t_eq 'in the same workflow' test "$(of gc.step_id)"
t_status 'the Tester is blocked' 0 receipt tester bulletfarm/tester/v1 '{status:"blocked", worktree:$tree, branch:$branch, blocked_reason:"No test data."}'
driven 'the workflow ends once more'
t_eq 'the run offers the test alone' 'test: No test data. -> test' "$(failure)"

t_status 'resume the test' 0 bf resume "$run" --json
driven 'the Tester works again'
t_status 'the Tester is done' 0 receipt tester bulletfarm/tester/v1 '{status:"done", worktree:$tree, branch:$branch, head_sha:$head,
  commands:[{name:"test",command:"test -f src/value",exit_code:0}], acceptance:[{criterion:"Report a value.",test_ids:["value"],result:"pass",evidence:"src/value",commands:["test"]}]}'
attempt="$step"
driven 'the gate waits for the forge and publishes'
t_eq 'without another attempt' '' "$step"
t_eq 'the run is a draft' closed/draft "$(field .status)/$(field '.metadata["bf.phase"]')"
t_eq 'the first attempt passed, after waiting' '1 0 yes' "$(engine bd show "$attempt-gate" --json | jq -r '.[0].metadata | "\(.["bf.gate_attempt"]) \(.["bf.gate_exit"]) \(if (.["bf.gate_infra_retries"]|tonumber) > 0 then "yes" else "no" end)"')"

# A unit whose Hand used its last attempt starts no Tester.
gate="$city/.gc/refuse"; printf '#!/bin/sh\nexit 1\n' > "$gate"; chmod +x "$gate"
unit="$(engine bd create 'A unit' --type convoy --silent)" || exit 1
cooked="$(engine formula cook bulletfarm-unit-tested --attach "$unit" --var implementer=fixture/bulletfarm.backend --var "unit_gate=$gate" --var tester=fixture/bulletfarm.tester --var "tester_gate=$gate" --json)" || exit 1
hand() { jq -er --arg s "bulletfarm-unit-tested.$1" '.id_mapping[$s]' <<< "$cooked"; }
engine bd update "$(hand implement)" --set-metadata gc.max_attempts=1 >/dev/null && engine bd close "$(hand implement.iteration.1)" >/dev/null || exit 1
t_status 'the Hand step fails' 0 engine convoy control "$(hand implement)"
t_eq 'no session can claim the test' 0 "$(engine bd ready --limit 0 --json | jq '[.[]|select((.metadata["gc.routed_to"] // "")|startswith("fixture/bulletfarm."))]|length')"
t_status 'the unit settles' 0 engine convoy control "$(hand workflow-finalize)"
t_eq 'as failed' fail "$(engine bd show "$(jq -r .root_id <<< "$cooked")" --json | jq -r '.[0].metadata["gc.outcome"]')"
t_done
