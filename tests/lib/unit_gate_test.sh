. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/worktree.sh"
t_scratch
city="$T_SCRATCH/city"; rig="$T_SCRATCH/rig"; base="$T_SCRATCH/work trees"
mkdir -p "$rig/.bulletfarm" "$city/.gc/bulletfarm/profiles/widget"
git -C "$rig" init -q
git -C "$rig" config user.name "Fixture"
git -C "$rig" config user.email "fixture@example.invalid"
cat > "$rig/.bulletfarm/profile.toml" <<'TOML'
schema = 1
languages = []
[surfaces]
client = ["client/**"]
server = ["server/**"]
[commands]
install = "echo install-dependencies"
test = "echo global-check"
[surface_commands.client]
test = "echo client-check; test -f 'client/it works'"
[surface_commands.server]
test = "bf-fixture-tool-missing"
TOML
git -C "$rig" add . && git -C "$rig" commit -qm profile || exit 1
sha="$(git -C "$rig" rev-parse HEAD)"
tree="$base/run-1/units/widget"
mkdir -p "$(dirname "$tree")"
git -C "$rig" worktree add -qb bulletfarm/unit-run-1/widget "$tree" "$sha" || exit 1
git -C "$tree" commit -q --allow-empty -m 'Start the unit' || exit 1
own="$(git -C "$tree" rev-parse HEAD)"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/widget/confirmed.sha256"
export GC_BIN="$T_SCRATCH/gc" GC_BEAD_ID=iteration BF_FIXTURE_DIR="$T_SCRATCH"
cat > "$GC_BIN" <<'FAKE'
#!/bin/bash
[ "$1" = --city ] && [ "$3" = --rig ] && [ "$4" = widget ] && [ "$5" = bd ] || exit 1
case "$6" in
show) cat "$BF_FIXTURE_DIR/$7.json" ;;
list)
  case " $* " in *' bf.run_id='*) jq -s . "$BF_FIXTURE_DIR/unit.json"; exit ;; esac
  if [ -f "$BF_FIXTURE_DIR/gate-record.json" ]; then jq -s . "$BF_FIXTURE_DIR/gate-record.json"; else echo '[]'; fi ;;
create)
  shift 6
  while [ "$#" -gt 0 ] && [ "$1" != --metadata ]; do shift; done
  [ "$#" = 2 ] || exit 1
  jq -n --argjson metadata "$2" '{id:"iteration-gate",metadata:$metadata,status:"closed"}' > "$BF_FIXTURE_DIR/gate-record.json" ;;
update)
  id="$7"; shift 7
  target="$BF_FIXTURE_DIR/$id.json"
  [ "$id" != iteration-gate ] || target="$BF_FIXTURE_DIR/gate-record.json"
  while [ "$#" -gt 0 ]; do
    if [ "$1" = --set-metadata ]; then
      key="${2%%=*}"; value="${2#*=}"
      jq --arg key "$key" --arg value "$value" '.metadata[$key]=$value' "$target" > "$target.next" || exit 1
      mv -f "$target.next" "$target"
      shift 2
    elif [ "$1" = --metadata ]; then
      jq --argjson metadata "$2" '.metadata += $metadata' "$target" > "$target.next" || exit 1
      mv -f "$target.next" "$target"
      shift 2
    else exit 1; fi
  done ;;
close) echo "$7" >> "$BF_FIXTURE_DIR/closed" ;;
*) exit 1 ;;
esac
FAKE
chmod +x "$GC_BIN"
echo '{"id":"iteration","metadata":{"gc.root_bead_id":"root"}}' > "$T_SCRATCH/iteration.json"
echo '[{"id":"root","metadata":{"gc.drain_member_id":"unit"}}]' > "$T_SCRATCH/root.json"
assign() {
  jq -n --arg sha "$sha" --arg files "$1" '{id:"unit",metadata:{"bf.run_id":"run-1","bf.unit_id":"widget","bf.base_commit":$sha,"bf.unit_paths":$files}}' > "$T_SCRATCH/unit.json"
}
receipt_dir="$city/.gc/bulletfarm/receipts/run-1"
mkdir -p "$receipt_dir"
# The Go suite covers the schema engine. Pack-only fixtures can run on a
# host with gc and bd before the control center has been built.
if [ -z "${BULLETFARM_CC_BIN:-}" ]; then
  export BULLETFARM_CC_BIN="$T_SCRATCH/receipt-checker"
  cat > "$BULLETFARM_CC_BIN" <<'CHECKER'
#!/bin/bash
[ "$1" = check-receipt ] && [ -f "$2" ] && [ -f "$3" ] || exit 1
exit 0
CHECKER
  chmod +x "$BULLETFARM_CC_BIN"
fi
assign '["client/it works"]'
gate="$(bash "$T_ROOT/lib/unit-gate.sh" install "$city" widget "$rig" "$base")" || exit 1
t_status 'missing receipt returns to Hand' 1 "$gate"
jq -n --arg tree "$tree" --arg sha "$own" '{receipt:"bulletfarm/implementer/v1",role:"implementer",run_id:"run-1",unit_id:"widget",worktree:$tree,branch:"bulletfarm/unit-run-1/widget",bead_id:"iteration",attempt:1,status:"done",summary:"Scoped change",commits:[{sha:$sha,subject:"Implement the unit"}],files:[{path:"client/it works",status:"added"}],outside_surface:[],commands:[],acceptance:[{criterion:"Client works",met:true,evidence:"client check"}]}' > "$receipt_dir/iteration.json"
t_status 'failed scoped check' 1 "$gate"
t_contains 'failed command returned to engine' 'client-check' "$T_OUT"
t_eq 'durable stdout matches the failing command' client-check "$(jq -r '.metadata["bf.gate_stdout"] | split("\n") | .[3]' "$T_SCRATCH/gate-record.json")"
t_status 'durable stderr matches the failure delivered to the agent' 0 jq -e '.metadata["bf.gate_stderr"]|contains("failed (exit 1)")' "$T_SCRATCH/gate-record.json"
t_eq 'dependencies installed once before the checks' install-dependencies "$(jq -r '.metadata["bf.gate_stdout"] | split("\n") | .[1]' "$T_SCRATCH/gate-record.json")"
t_not_contains 'whole rig skipped' 'global-check' "$T_OUT"
t_eq 'unit remains open' no "$(if [ -f "$T_SCRATCH/closed" ]; then echo yes; else echo no; fi)"
# The base also holds the needed units' commits: they are not this unit's work.
cp -f "$receipt_dir/iteration.json" "$T_SCRATCH/own" && jq --arg sha "$sha" '.commits[0].sha=$sha' "$T_SCRATCH/own" > "$receipt_dir/iteration.json"
t_status 'a commit from before the unit returns to Hand' 1 "$gate"
t_contains 'names that commit' "reported commit $sha was there before this unit started" "$T_OUT"
cp -f "$T_SCRATCH/own" "$receipt_dir/iteration.json"
# A criterion verified by a command the receipt does not show passing.
jq '.acceptance[0].commands=["client-test"]' "$receipt_dir/iteration.json" > "$T_SCRATCH/mapped" && cp -f "$receipt_dir/iteration.json" "$T_SCRATCH/unmapped" && cp -f "$T_SCRATCH/mapped" "$receipt_dir/iteration.json"
t_status 'a mapping to an unlisted command returns to Hand' 1 "$gate"
t_contains 'names the criterion and the command' 'acceptance criterion "Client works" names client-test, which is not in this receipt' "$T_OUT"
jq '.acceptance[0].commands=["final_checks.absent"]' "$T_SCRATCH/unmapped" > "$receipt_dir/iteration.json"
t_status 'a mapping to an undeclared final check returns to Hand' 1 "$gate"
t_contains 'names the final check' 'names final_checks.absent, which the project profile does not declare' "$T_OUT"
cp -f "$T_SCRATCH/unmapped" "$receipt_dir/iteration.json"
assign '["server/tool"]'
# A program gates do not find is a setting: the step stops for a person at
# this attempt, whatever attempts are left, and the unit is given up.
cp -f "$T_SCRATCH/iteration.json" "$T_SCRATCH/iteration.saved"
halted() {
  echo '{"id":"iteration","metadata":{"gc.root_bead_id":"root","gc.logical_bead_id":"control","gc.attempt":"1"}}' > "$T_SCRATCH/iteration.json"
  echo '{"id":"control","metadata":{"gc.max_attempts":"3","gc.control_epoch":"4","gc.check_timeout":"30m"}}' > "$T_SCRATCH/control.json"
  echo '{"id":"run-1","metadata":{}}' > "$T_SCRATCH/run-1.json"
  assign '["server/tool"]'
  jq '.metadata["bf.unit_needs"]="[]"' "$T_SCRATCH/unit.json" > "$T_SCRATCH/needs" && mv -f "$T_SCRATCH/needs" "$T_SCRATCH/unit.json"
}
halted
t_status 'a missing program stops the step' 1 "$gate"
t_contains 'names the check and the program' "surface_commands.server.test needs bf-fixture-tool-missing, which gates do not find on their PATH" "$T_OUT"
t_contains 'and the way to give it to gates' 'run bulletfarm profile verify from a shell that finds it' "$T_OUT"
t_eq 'no further attempt starts' '1/5' "$(jq -r '.metadata | "\(.["gc.max_attempts"])/\(.["gc.control_epoch"])"' "$T_SCRATCH/control.json")"
t_eq 'the attempt is a hard failure with the reason' 'hard/true/surface_commands.server.test needs bf-fixture-tool-missing' \
  "$(jq -r '.metadata | "\(.["gc.failure_class"])/\(.["bf.gate_halted"])/\(.["gc.failure_reason"] | split(",")[0])"' "$T_SCRATCH/iteration.json")"
t_eq 'the unit failed and blocks the run' failed/blocked/widget \
  "$(jq -r '.metadata["bf.phase"]' "$T_SCRATCH/unit.json")/$(jq -r '.metadata | "\(.["bf.phase"])/\(.["bf.blocked_unit"])"' "$T_SCRATCH/run-1.json")"

# With the tool on the PATH recorded for the city, the same installed gate
# finds it in the environment gc gives it, where the folder is not on PATH.
mkdir -p "$T_SCRATCH/go/bin"
printf '#!/bin/sh\necho generated\n' > "$T_SCRATCH/go/bin/bf-fixture-tool-missing"
chmod +x "$T_SCRATCH/go/bin/bf-fixture-tool-missing"
(PATH="$T_SCRATCH/go/bin:$PATH"; . "$T_ROOT/lib/gate-env.sh"; bf_gate_path_record "$city")
halted
t_status 'the recorded tool passes the gate' 0 t_gc_gate "$city" /usr/bin/env BF_FIXTURE_DIR="$T_SCRATCH" "$gate"
t_contains 'and ran' generated "$T_OUT"
rm -f "$T_SCRATCH/closed"

# gc counts a gate that could not read its inputs as an attempt too. After the
# last one the unit has failed, and the run says so instead of waiting for it.
halted
jq '.metadata["gc.max_attempts"]="1"' "$T_SCRATCH/control.json" > "$T_SCRATCH/needs" && mv -f "$T_SCRATCH/needs" "$T_SCRATCH/control.json"
jq '.metadata["bf.base_commit"]="unknown"' "$T_SCRATCH/unit.json" > "$T_SCRATCH/needs" && mv -f "$T_SCRATCH/needs" "$T_SCRATCH/unit.json"
t_status 'an operator repeating the gate uses no attempt' 75 /bin/bash "$T_ROOT/lib/unit-gate.sh" verify-implementer "$city" widget "$rig" "$base"
t_eq 'so the unit is not given up' null "$(jq -r '.metadata["bf.phase"]' "$T_SCRATCH/unit.json")"
t_status 'the last attempt that could not be checked' 75 "$gate"
t_eq 'fails the unit and blocks the run' failed/blocked/widget \
  "$(jq -r '.metadata["bf.phase"]' "$T_SCRATCH/unit.json")/$(jq -r '.metadata | "\(.["bf.phase"])/\(.["bf.blocked_unit"])"' "$T_SCRATCH/run-1.json")"
t_eq 'and says why' 'The implementer gate did not pass attempt 1 of 1' "$(jq -r '.metadata["bf.blocked_reason"]' "$T_SCRATCH/run-1.json")"
jq '.metadata += {"bf.gate_halted":"true","gc.failure_reason":"A program is missing"}' "$T_SCRATCH/iteration.json" > "$T_SCRATCH/halted" && mv -f "$T_SCRATCH/halted" "$T_SCRATCH/iteration.json"
t_status 'a gate that halted its step for a person' 75 "$gate"
t_eq 'gives the run its reason' 'A program is missing' "$(jq -r '.metadata["bf.blocked_reason"]' "$T_SCRATCH/run-1.json")"
mv -f "$T_SCRATCH/iteration.saved" "$T_SCRATCH/iteration.json"
assign '["client/it works"]'
mkdir -p "$tree/client"
touch "$tree/client/it works"
t_status 'uncommitted changes' 1 "$gate"
git -C "$tree" add client && git -C "$tree" commit -qm 'Implement the unit' || exit 1
t_status 'passing retry' 0 "$gate"
t_eq 'only gate closes the unit' unit "$(cat "$T_SCRATCH/closed")"
mkdir -p "$tree/server"; touch "$tree/server/other"
git -C "$tree" add server && git -C "$tree" commit -qm 'Touch a second area' || exit 1
t_status 'uses actual changed files too' 0 "$gate"
t_contains 'mixed changes trigger global checks' 'global-check' "$T_OUT"
jq '.metadata += {"bf.implementation_role":"frontend","bf.tester":"false"}' "$T_SCRATCH/unit.json" > "$T_SCRATCH/specialist.json"
mv -f "$T_SCRATCH/specialist.json" "$T_SCRATCH/unit.json"
printf '%s\n' '{"id":"iteration","metadata":{"gc.root_bead_id":"root","gc.routed_to":"widget/bulletfarm.backend"}}' > "$T_SCRATCH/iteration.json"
t_status 'wrong specialist cannot submit a valid Hand receipt' 1 "$gate"
t_contains 'mismatched pool identified' 'assigned specialist pool' "$T_OUT"
jq '.metadata["bf.implementation_role"]="security"' "$T_SCRATCH/unit.json" > "$T_SCRATCH/specialist.json"
mv -f "$T_SCRATCH/specialist.json" "$T_SCRATCH/unit.json"
printf '%s\n' '{"id":"iteration","metadata":{"gc.root_bead_id":"root","gc.routed_to":"widget/bulletfarm.security"}}' > "$T_SCRATCH/iteration.json"
t_status 'Security Hand passes through the same targeted unit gate' 0 "$gate"
t_contains 'which does not repeat a check on unchanged files' 'Checking test: not run again: it passed on the same files at' "$T_OUT"
t_not_contains 'so it did not run' 'global-check' "$T_OUT"
t_contains 'while dependencies are installed' 'install-dependencies' "$T_OUT"
t_status 'unrequested Tester cannot release the unit' 1 /bin/bash "$T_ROOT/lib/unit-gate.sh" verify-tester "$city" widget "$rig" "$base"
t_contains 'per-unit tester decision enforced' 'no Tester assignment' "$T_OUT"
git -C "$tree" checkout -qb other
t_status 'wrong branch' 75 "$gate"
rm -f "$T_SCRATCH/root.json"
t_status 'store unavailable' 75 env BF_GATE_PAUSE=1000 "$gate"
t_done
