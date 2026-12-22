# Opt in to the real gc/bd integration: units that need others, and a run
# whose unit was blocked or failed. A dependent unit starts from the verified
# code of its needs, brought in by their gates; `bulletfarm resume` continues
# only the unit that stopped, first with its gate alone when the work is
# committed, and the dependents and the integration follow in the workflows
# they already have. Only a local bare remote and the offline forge are used,
# and the driver plays the agents.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then
  printf '  skipped live gc fixture (BF_TEST_PIPELINE_LIVE=1 to run)\n'
  t_done
fi
t_scratch
s="$T_SCRATCH"; city="$s/city"; rig="$s/rig"; remote="$s/remote.git"; run=report-run
export GC_HOME="$s/gc-home" BULLETFARM_WORKTREE_BASE="$s/worktrees"
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST
mkdir -p "$GC_HOME" "$s/bin" "$s/forge" "$s/responses"
# Never the host's own supervisor: an address nothing listens on.
printf '[supervisor]\nport = %s\n' "$(ruby --disable-gems -rsocket -e 'TCPServer.open("127.0.0.1", 0) { |t| puts t.addr[1] }')" > "$GC_HOME/supervisor.toml"
git init --bare -q "$remote" && git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name Fixture && git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/report" "$rig/src" "$rig/.bulletfarm"
echo 'Report four values.' > "$rig/specs/report/source.md"
echo seed > "$rig/src/seed"
# The check needs a tool of the host, which the driver takes away and returns.
touch "$s/tool"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["src/**"]\n[commands]\ntest="test -f %s/tool"\n' "$s" > "$rig/.bulletfarm/profile.toml"
cat > "$rig/specs/report/design.md" <<'DESIGN'
# Report four values

Each unit writes one value. `total` reads the values of `left` and `right`,
and `page` shows the total.

```bulletfarm-plan
{"schema":2,"token_budget":4000,"not_needed":[],"units":[
{"id":"left","role":"backend","tester":true,"title":"Write the left value","surface":["src/left"],"acceptance":["src/left holds left."],"needs":[]},
{"id":"right","role":"backend","tester":false,"title":"Write the right value","surface":["src/right"],"acceptance":["src/right holds right."],"needs":[]},
{"id":"total","role":"backend","tester":false,"title":"Write the total","surface":["src/total"],"acceptance":["src/total holds total."],"needs":["left","right"]},
{"id":"page","role":"frontend","tester":false,"title":"Show the total","surface":["src/page"],"acceptance":["src/page holds page."],"needs":["total"]}]}
```
DESIGN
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
chmod +x "$s/bin/gh" "$s/bin/claude"
t_build_control_center || exit 1
ln -s "$BULLETFARM_CC_BIN" "$s/bin/bulletfarm-cc"
# gc puts bd's directory first on a gate's PATH: it must be the fakes'.
ln -s "$(command -v bd)" "$s/bin/bd"
export PATH="$s/bin:$PATH" BULLETFARM_FORGE=github BULLETFARM_FORGE_REPO=example-org/widgets BULLETFARM_FORGE_HOST=fixture.invalid
"$T_ROOT/city/create.sh" --city "$city" --rig-name fixture --rig-prefix report --rig-path "$rig" --default-branch main > "$s/create.log" 2>&1 || { cat "$s/create.log"; exit 1; }
trap 'if [ "${BASH_SUBSHELL:-0}" = 0 ]; then t_stop_city "$city" "$rig"; t_cleanup; fi' EXIT
mkdir -p "$city/.gc/bulletfarm/profiles/fixture"
pin="$(shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1)"
echo "$pin" > "$city/.gc/bulletfarm/profiles/fixture/confirmed.sha256"

# A run whose design is approved; planning has its own live test.
/bin/bash -c '. "$1/lib/worktree.sh"; bf_worktree_run "$2" "$3" "$4" main "$5"' _ "$T_ROOT" "$rig" "$BULLETFARM_WORKTREE_BASE" "$run" "$start" > /dev/null 2>&1 || exit 1
digest="$(shasum -a 256 "$rig/specs/report/design.md" | cut -d' ' -f1)"
metadata="$(jq -nc --arg start "$start" --arg digest "$digest" --arg pin "$pin" '{"bf.rig":"fixture","bf.flow":"full","bf.mode":"manual","bf.phase":"approved",
  "bf.crew_policy":"specialists","bf.spec_dir":"specs/report","bf.target":"main","bf.start_commit":$start,"bf.design_commit":$start,"bf.design_sha256":$digest,
  "bf.plan_generation":"1","bf.profile_sha256":$pin,"bf.forge":"github","bf.forge_repo":"example-org/widgets","bf.forge_host":"fixture.invalid"}')"
gc --city "$city" --rig fixture bd create 'Report four values' --id "$run" --force --type convoy --labels owned --metadata "$metadata" --silent > /dev/null || exit 1
t_status 'blocked and failed units resume, and the run reaches its draft' 0 \
  ruby --disable-gems "$T_ROOT/tests/fixtures/pipeline/drive-units.rb" "$T_ROOT" "$city" "$rig" "$BULLETFARM_WORKTREE_BASE" "$run" "$s/tool"
[ "$T_FAILS" = 0 ] || printf '%s\n' "$T_OUT"
t_done
