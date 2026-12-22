# Opt in to the real gc/bd integration. A full run whose integrate gate cannot
# publish because the forge repository setting is missing fails its step once.
# The operator fixes the setting and resumes: the publication gate publishes
# the verified run branch with no agent work and exactly one draft. Only the
# local bare Git remote and an offline forge are used.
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
t_status 'failed publication resumes to a draft' 0 env BF_DRIVE_RESUME_PUBLICATION=1 \
  ruby --disable-gems "$T_ROOT/tests/fixtures/pipeline/drive.rb" "$T_ROOT" "$city" "$rig"
t_eq 'exactly one draft publication' 1 "$(cat "$s/forge/calls" 2>/dev/null | awk '/POST repos\/example-org\/widgets\/pulls($| )/{n++} END {print n+0}')"
run="$(gc --city "$city" --rig fixture bd list --all --type convoy --json | jq -r '[.[] | select(.metadata["bf.flow"]=="full")][0].id')"
t_eq 'one resume round recorded' publish/integrate "$(gc --city "$city" --rig fixture bd show "$run-resume-1" --json | jq -r '.[0].metadata | "\(.["bf.resume_action"])/\(.["bf.resume_step"])"')"
t_eq 'the Integrator worked once' 1 "$(grep -l '"role":"integrator"' "$city/.gc/bulletfarm/receipts/$run"/*.json | wc -l | tr -d ' ')"
t_done
