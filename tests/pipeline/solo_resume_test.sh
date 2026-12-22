# Opt in to the real gc/bd integration: Solo committed its work and its gate
# halted, because gates do not find a program the checks need. Once the program
# is back, resume runs that gate on the committed work: no Solo starts, the
# Tester follows and the draft is published. Only a local bare remote and the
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
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["src/**"]\n[commands]\ntest="demo-tool src/value"\n' > "$rig/.bulletfarm/profile.toml"
git -C "$rig" add . && git -C "$rig" commit -qm Seed && git -C "$rig" remote add origin "$remote" && git -C "$rig" push -qu origin main || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
cp -Rf "$T_ROOT/tests/fixtures/forge/github/." "$s/responses/"
cat > "$s/bin/gh" <<STUB
#!/bin/bash
[ "\$1" != auth ] || exit 0
export BF_FAKE_DIR="$s/responses" BF_FAKE_STATE="$s/forge"
exec "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "\$@"
STUB
printf '#!/bin/bash\n[ "$*" = "auth status" ]\n' > "$s/bin/claude"
# The check needs a program of the host, which the test takes away and returns.
printf '#!/bin/sh\ntest -f "$1"\n' > "$s/demo-tool"
chmod +x "$s/demo-tool" && cp -f "$s/demo-tool" "$s/bin/demo-tool" || exit 1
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

t_status 'dispatch a tested direct run' 0 bf dispatch specs/report --flow direct --questions assume --json
run="$(jq -r .run_id <<< "$T_OUT")"
tree="$BULLETFARM_WORKTREE_BASE/$run/run"
driven 'Solo implements'
t_eq 'the spec' solo "$(of gc.step_id)"
mkdir -p "$tree/src" && echo ours > "$tree/src/value" && git -C "$tree" add . && git -C "$tree" commit -qm Implement || exit 1
head="$(git -C "$tree" rev-parse HEAD)"
t_status 'Solo is done' 0 receipt solo bulletfarm/solo/v1 '{status:"done", worktree:$tree, branch:$branch, commits:[{sha:$head,subject:"Implement"}],
  files:[{path:"src/value",status:"added"}], commands:[{name:"test",command:"demo-tool src/value",exit_code:0}],
  acceptance:[{criterion:"Report a value.",met:true,evidence:"src/value",commands:["test"],test_ids:["value"]}]}'
rm -f "$s/bin/demo-tool"
driven 'the gate halts and the workflow ends'
t_eq 'without another Solo or the Tester' '' "$step"
t_contains 'the run names the missing program' 'solo: test needs demo-tool' "$(failure)"
t_contains 'and offers Solo' '-> solo' "$(failure)"
failed="$(field '.metadata["bf.build_workflow"]')"

cp -f "$s/demo-tool" "$s/bin/demo-tool"
t_status 'resume once the program is back' 0 bf resume "$run" --json
t_contains 'starts with the gate' 'Solo works only if the gate refuses' "$(jq -r .summary <<< "$T_OUT")"
t_status 'a second resume' 1 bf resume "$run" --json
t_contains 'has nothing to do' 'nothing to resume' "$T_OUT"
driven 'the gate passes the committed work'
t_eq 'the Tester is next, not Solo' test "$(of gc.step_id)"
root="$(field '.metadata["bf.build_workflow"]')"
t_eq 'in the resumed workflow' "$root/yes" "$(of gc.root_bead_id)/$([ "$root" != "$failed" ] && echo yes || echo no)"
t_eq 'Solo had one attempt there, which no agent claimed' '[""]' "$(engine bd list --all --limit 0 --include-ephemeral --metadata-field "gc.root_bead_id=$root" --json |
  jq -c '[.[] | select(.metadata["gc.step_id"] == "solo" and ((.metadata["gc.kind"] // "") | IN("", "task"))) | .metadata["gc.session_id"] // ""]')"
t_eq 'the gate recorded the same commit' "$head" "$(field '.metadata["bf.solo_head"]')"
t_status 'the Tester is done' 0 receipt tester bulletfarm/tester/v1 '{status:"done", worktree:$tree, branch:$branch, head_sha:$head,
  commands:[{name:"test",command:"demo-tool src/value",exit_code:0}], acceptance:[{criterion:"Report a value.",test_ids:["value"],result:"pass",evidence:"src/value",commands:["test"]}]}'
driven 'the workflow ends'
t_eq 'the run is a draft of that commit' "closed/draft/$head" "$(field .status)/$(field '.metadata["bf.phase"]')/$(field '.metadata["bf.published_head"]')"
t_done
