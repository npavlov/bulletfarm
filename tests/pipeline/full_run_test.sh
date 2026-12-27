# Opt in to the real gc/bd integration. The worker fixture writes receipts in
# a fresh city. Only the local bare Git remote and an offline forge are used.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then
  printf '  skipped live gc fixture (BF_TEST_PIPELINE_LIVE=1 to run)\n'
  t_done
fi
t_scratch
s="$T_SCRATCH"; city="$s/city"; rig="$s/rig"; remote="$s/remote.git"
t_claude_trusts "$s/claude-config" "$rig"
git init --bare -q "$remote" && git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name "Fixture"
git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/report" "$rig/.bulletfarm" "$s/bin" "$s/forge"
echo 'Report includes both fields.' > "$rig/specs/report/source.md"
cat > "$rig/.bulletfarm/profile.toml" <<'PROFILE'
schema=1
languages=[]
[surfaces]
source=["src/**"]
[commands]
test="test -f specs/report/source.md"
PROFILE
# The project tracks a Beads database of its own: the run's PR must not touch it.
mkdir "$rig/.beads"; printf 'issue-prefix: wid\n' > "$rig/.beads/config.yaml"; printf '{"database":"wid"}\n' > "$rig/.beads/metadata.json"
git -C "$rig" add . && git -C "$rig" commit -qm Seed &&
  git -C "$rig" remote add origin "$remote" && git -C "$rig" push -qu origin main || exit 1
cat > "$s/bin/gh" <<'STUB'
#!/bin/bash
if [ "$1" = auth ]; then exit 0; fi
fixture="$(cd "$(dirname "$0")" && pwd -P)"
export BF_FAKE_DIR="$fixture/../forge-responses" BF_FAKE_STATE="$fixture/../forge"
exec "$(cat "$fixture/forge-fixtures")/fake-cli.sh" "$@"
STUB
cat > "$s/bin/claude" <<'STUB'
#!/bin/bash
[ "$*" = 'auth status' ]
STUB
cp -Rf "$T_ROOT/tests/fixtures/forge/github" "$s/forge-responses"
printf '%s\n' "$T_ROOT/tests/fixtures/forge" > "$s/bin/forge-fixtures"
ln -s "$(command -v bd)" "$s/bin/bd"
chmod +x "$s/bin/gh" "$s/bin/claude"
export PATH="$s/bin:$PATH" BULLETFARM_FORGE=github BULLETFARM_FORGE_REPO=example-org/widgets BULLETFARM_FORGE_HOST=fixture.invalid
export BF_FAKE_DIR="$T_ROOT/tests/fixtures/forge/github" BF_FAKE_STATE="$s/forge"
if [ -z "${BULLETFARM_CC_BIN:-}" ]; then
  export BULLETFARM_CC_BIN="$s/bulletfarm-cc"
  (cd "$T_ROOT/control-center" && go build -o "$BULLETFARM_CC_BIN" ./cmd/bulletfarm-cc) || exit 1
fi
ln -s "$BULLETFARM_CC_BIN" "$s/bin/bulletfarm-cc"
"$T_ROOT/city/create.sh" --city "$city" --rig-name fixture --rig-path "$rig" --default-branch main > "$s/create.log" 2>&1 || { cat "$s/create.log"; exit 1; }
trap 'if [ "${BASH_SUBSHELL:-0}" = 0 ]; then t_stop_city "$city" "$rig"; t_cleanup; fi' EXIT
mkdir -p "$city/.gc/bulletfarm/profiles/fixture"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/fixture/confirmed.sha256"
t_status 'actual full pipeline reaches a checked draft' 0 ruby --disable-gems "$T_ROOT/tests/fixtures/pipeline/drive.rb" "$T_ROOT" "$city" "$rig"
t_eq 'one draft publication' 1 "$(awk '/POST repos\/example-org\/widgets\/pulls($| )/{n++} END {print n+0}' "$s/forge/calls" 2>/dev/null)"
branch="$(git -C "$remote" for-each-ref --format='%(refname:short)' 'refs/heads/bulletfarm/run-*' | head -n 1)"
t_contains 'the published branch holds the work' 'specs/report/' "$(git -C "$remote" diff --name-only main "$branch")"
t_eq "and nothing of the project's .beads/" "$(git -C "$remote" rev-parse main:.beads)" "$(git -C "$remote" rev-parse "$branch:.beads")"
t_not_contains 'no checkout of the run has it on disk' .beads "$(ls -A "$city/.gc/bulletfarm/worktrees"/*/*/run 2>/dev/null)"
t_eq "the rig's checkout is as the project left it" '' "$(git -C "$rig" status --porcelain=v1 --untracked-files=all)"
# The real bead store finds the published run; the fake forge has no such
# revision, which is unknown and never passed.
checks() { BF_FAKE_SCENARIO=checks_none "$T_ROOT/bin/bulletfarm" --city "$city" --rig fixture checks --json "$@"; }
t_status 'finished runs are read for their checks' 0 checks
t_eq 'one published run, state unknown' '1 unknown' "$(jq -r '"\(.runs | length) \(.runs[0].checksState)"' <<< "$T_OUT")"
t_status 'and the run itself' 0 checks "$(jq -r '.runs[0].runId' <<< "$T_OUT")"
t_eq 'bound to its published revision' 'unknown 40' "$(jq -r '"\(.checksState) \(.headSha | length)"' <<< "$T_OUT")"
t_done
