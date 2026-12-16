# Exercise the operator entry point and native gate against a synthetic local
# HTTP product. No harness login, external network, or forge is involved.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then t_done; fi
t_scratch
city="$T_SCRATCH/city"; rig="$T_SCRATCH/rig"; qa=""
export GC_HOME="$T_SCRATCH/gc-home" BULLETFARM_WORKTREE_BASE="$T_SCRATCH/trees"
mkdir -p "$rig/specs/change" "$rig/.bulletfarm" "$GC_HOME"
git init -q "$rig"
printf 'Feature records a reply.\n' > "$rig/specs/change/source.md"
cat > "$rig/.bulletfarm/profile.toml" <<'PROFILE'
schema = 1
languages = []
[surfaces]
all = ["**"]
[commands]
start = "exec ruby --disable-gems serve.rb"
stop = "test -d \"$BF_ENV_DATA\""
[environment]
health = 'curl -fsS "$BF_ENV_URL"'
url = "http://127.0.0.1:{port}/"
PROFILE
cat > "$rig/serve.rb" <<'RUBY'
require 'socket'
server = TCPServer.new(ENV.fetch('BF_ENV_HOST'), Integer(ENV.fetch('BF_ENV_PORT')))
loop do
  socket = server.accept
  first = socket.gets.to_s
  while (line = socket.gets) && line != "\r\n"; end
  body = first.start_with?('GET /result ') ? 'recorded' : 'ready'
  socket.write("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: #{body.bytesize}\r\n\r\n#{body}")
  socket.close
end
RUBY
git -C "$rig" add . && git -C "$rig" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm 'Finished feature' || exit 1
head="$(git -C "$rig" rev-parse HEAD)"
"$T_ROOT/city/create.sh" --city "$city" --rig-name demo --rig-path "$rig" > "$T_SCRATCH/create.log" 2>&1 || { cat "$T_SCRATCH/create.log"; exit 1; }
trap 'if [ -n "$qa" ]; then "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo env stop "$qa" >/dev/null 2>&1 || true; fi; t_stop_control_center; gc stop "$city" >/dev/null 2>&1 || true; t_cleanup' EXIT
if [ -z "${BULLETFARM_CC_BIN:-}" ]; then
  export BULLETFARM_CC_BIN="$T_SCRATCH/bulletfarm-cc"
  (cd "$T_ROOT/control-center" && go build -o "$BULLETFARM_CC_BIN" ./cmd/bulletfarm-cc) || exit 1
fi
t_start_control_center "$city" demo || exit 1
profile_dir="$city/.gc/bulletfarm/profiles/demo"
mkdir -p "$profile_dir"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$profile_dir/confirmed.sha256"
engine() { gc --city "$city" --rig demo "$@"; }
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo "$@"; }
# Run gc's native control for a step. gc records only action=fail; when the
# gate does not pass, stop with the gate's own reason rather than fail later
# on a step that never ran.
native_gate() {
  t_status "$1" 0 engine convoy control "$2"
  t_contains "$1: action" 'action=pass' "$T_OUT"
  case "$T_OUT" in *action=pass*) return 0 ;; esac
  printf '  gate reason: %s\n' "$(engine bd show "$2" --json | jq -r '.[0].metadata["gc.attempt_log"] // "[]" | fromjson | map(.reason) | join("; ")')"
  t_done
}
source_id="$(engine bd create 'Finished fixture' --type convoy --metadata '{"bf.flow":"direct","bf.phase":"draft","bf.rig":"demo","bf.spec_dir":"specs/change"}' --silent)" || exit 1
t_status 'on-demand QA rejects an unfinished convoy' 1 bf qa "$source_id"
reports="$city/.gc/bulletfarm/receipts/$source_id"; mkdir -p "$reports"
jq -n --arg source "$source_id" '{role:"solo",run_id:$source,status:"done",acceptance:[{criterion:"The result is recorded."}]}' > "$reports/solo.json"
jq -n --arg source "$source_id" '{role:"tester",run_id:$source,status:"done",manual_qa:[{criterion:"Graphical control is keyboard accessible.",reason:"Needs a browser."}]}' > "$reports/tester.json"
engine bd update "$source_id" --set-metadata "bf.published_head=$head" --set-metadata "bf.solo_receipt=$reports/solo.json" --set-metadata "bf.tester_receipt=$reports/tester.json" >/dev/null || exit 1
engine bd close "$source_id" >/dev/null || exit 1
source_status="$(git -C "$rig" status --porcelain --untracked-files=no)"
start="$(bf qa "$source_id" --json)" || exit 1
qa="$(jq -er .qaRunId <<< "$start")" || exit 1
t_eq 'separate active QA convoy at published head' "$head/running" "$(jq -r '.headSha+"/"+.state' <<< "$start")"
t_eq 'concurrent dispatch reuses active QA' "$qa" "$(bf qa "$source_id" --json | jq -r .qaRunId)"
tree="$BULLETFARM_WORKTREE_BASE/$qa/run"
t_eq 'isolated QA checkout pinned to published commit' "$head" "$(git -C "$tree" rev-parse HEAD)"
drive() { ruby --disable-gems "$T_ROOT/commands/qa/drive.rb" "$city" demo "$qa" "$@"; }
t_status 'origin cannot escape isolated preview' 1 drive recorded-result demo-step 1 GET '//example.invalid/no'
root="$(engine bd show "$qa" --json | jq -r '.[0].metadata["bf.qa_workflow"]')"
rows="$(engine bd list --all --include-ephemeral --limit 0 --metadata-field "gc.root_bead_id=$root" --json)"
id="$(jq -er '.[]|select(.metadata["gc.step_ref"]=="plan.iteration.1")|.id' <<< "$rows")" || exit 1
control="$(jq -er '.[]|select(.metadata["gc.kind"]=="ralph" and .metadata["gc.step_id"]=="plan")|.id' <<< "$rows")" || exit 1
dest="$city/.gc/bulletfarm/receipts/$qa/$id.json"
jq -n --arg source "$source_id" --arg qa "$qa" --arg head "$head" --arg id "$id" \
  '{receipt:"bulletfarm/qa-plan/v1",role:"qa-planner",run_id:$qa,source_run_id:$source,head_sha:$head,bead_id:$id,attempt:1,status:"done",summary:"Planned HTTP and browser scenarios.",scenarios:[
   {id:"recorded-result",criterion:"The result is recorded.",driver:"http",action:"GET /result",expected:"The recorded result is returned."},
   {id:"keyboard-control",criterion:"Graphical control is keyboard accessible.",driver:"browser",action:"Focus and activate the control.",expected:"The control responds to keyboard input."}]}' > "$dest"
engine bd close "$id" >/dev/null || exit 1
native_gate 'native QA gate validates the criterion-linked plan' "$control"
# The steps share a gc scope: its check releases the next one.
settled="$(jq -er '.[]|select(.metadata["gc.kind"]=="scope-check" and .metadata["gc.step_id"]=="plan")|.id' <<< "$rows")" || exit 1
t_status 'the plan settles in its scope' 0 engine convoy control "$settled"
rows="$(engine bd list --all --include-ephemeral --limit 0 --metadata-field "gc.root_bead_id=$root" --json)"
id="$(jq -er '.[]|select(.metadata["gc.step_ref"]=="exercise.iteration.1")|.id' <<< "$rows")" || exit 1
observed="$(drive recorded-result "$id" 1 GET /result)" || exit 1
t_eq 'driver exercised HTTP product after planning' '200/recorded' "$(jq -r '(.status|tostring)+"/"+.body' <<< "$observed")"
rows="$(engine bd list --all --include-ephemeral --limit 0 --metadata-field "gc.root_bead_id=$root" --json)"
id="$(jq -er '.[]|select(.metadata["gc.step_ref"]=="exercise.iteration.1")|.id' <<< "$rows")" || exit 1
control="$(jq -er '.[]|select(.metadata["gc.kind"]=="ralph" and .metadata["gc.step_id"]=="exercise")|.id' <<< "$rows")" || exit 1
dest="$city/.gc/bulletfarm/receipts/$qa/$id.json"
jq -n --arg source "$source_id" --arg qa "$qa" --arg head "$head" --arg id "$id" --arg ref "$(jq -r .id <<< "$observed")" \
  '{receipt:"bulletfarm/manual-qa/v1",role:"manual-qa",run_id:$qa,source_run_id:$source,head_sha:$head,bead_id:$id,attempt:1,status:"done",summary:"Result recorded; browser scenario untested.",criteria:[
   {scenario_id:"recorded-result",criterion:"The result is recorded.",result:"pass",action:"GET /result",evidence:"200 recorded",interaction_ids:[$ref]},
   {scenario_id:"keyboard-control",criterion:"Graphical control is keyboard accessible.",result:"untested",action:"Checked Playwright MCP availability",evidence:"Playwright MCP is unavailable in this fixture."}]}' > "$dest"
engine bd close "$id" >/dev/null || exit 1
native_gate 'native QA gate accepts evidence and releases preview' "$control"
t_eq 'preview stopped' stopped "$(bf env status "$qa" --json | jq -r .state)"
t_status 'feature history contains every result and original published head' 0 jq -e --arg head "$head" \
  '.reports[0] | .state=="done" and .headSha==$head and (.criteria|map(.result))==["pass","untested"]' <<< "$(bf qa reports "$source_id" --json)"
t_contains 'human-readable QA history is also available through the pack CLI' '[untested] Graphical control is keyboard accessible.'   "$(engine bulletfarm qa reports "$source_id")"
# A plan that cannot be written ends this QA run: the preview is released at
# once, and no session is started for the exercise step.
start="$(bf qa "$source_id" --json)" || exit 1
qa="$(jq -er .qaRunId <<< "$start")" || exit 1
root="$(engine bd show "$qa" --json | jq -r '.[0].metadata["bf.qa_workflow"]')"
rows="$(engine bd list --all --include-ephemeral --limit 0 --metadata-field "gc.root_bead_id=$root" --json)"
id="$(jq -er '.[]|select(.metadata["gc.step_ref"]=="plan.iteration.1")|.id' <<< "$rows")" || exit 1
control="$(jq -er '.[]|select(.metadata["gc.kind"]=="ralph" and .metadata["gc.step_id"]=="plan")|.id' <<< "$rows")" || exit 1
jq -n --arg source "$source_id" --arg qa "$qa" --arg head "$head" --arg id "$id" \
  '{receipt:"bulletfarm/qa-plan/v1",role:"qa-planner",run_id:$qa,source_run_id:$source,head_sha:$head,bead_id:$id,attempt:1,status:"blocked",
    summary:"The spec cannot be exercised.",blocked_reason:"The spec names a screen this build does not have."}' > "$city/.gc/bulletfarm/receipts/$qa/$id.json"
engine bd close "$id" >/dev/null || exit 1
t_status 'a blocked plan fails its step' 0 engine convoy control "$control"
t_eq 'no session can claim the exercise step' 0 "$(engine bd ready --limit 0 --json | jq '[.[]|select((.metadata["gc.routed_to"] // "")|endswith("bulletfarm.manual-qa"))]|length')"
t_eq 'the preview is released' stopped "$(bf env status "$qa" --json | jq -r .state)"
t_eq 'the run is blocked with the reason' 'blocked/The spec names a screen this build does not have.' \
  "$(bf qa reports "$source_id" --json | jq -r --arg qa "$qa" '.reports[]|select(.qaRunId==$qa)|"\(.state)/\(.blockedReason)"')"
t_eq 'source checkout unchanged' "$source_status" "$(git -C "$rig" status --porcelain --untracked-files=no)"
t_done
