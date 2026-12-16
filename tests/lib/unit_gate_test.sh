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
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/widget/confirmed.sha256"
export GC_BIN="$T_SCRATCH/gc" GC_BEAD_ID=iteration BF_FIXTURE_DIR="$T_SCRATCH"
cat > "$GC_BIN" <<'FAKE'
#!/bin/bash
[ "$1" = --city ] && [ "$3" = --rig ] && [ "$4" = widget ] && [ "$5" = bd ] || exit 1
case "$6" in
show) cat "$BF_FIXTURE_DIR/$7.json" ;;
list)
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
jq -n --arg tree "$tree" --arg sha "$sha" '{receipt:"bulletfarm/implementer/v1",role:"implementer",run_id:"run-1",unit_id:"widget",worktree:$tree,branch:"bulletfarm/unit-run-1/widget",bead_id:"iteration",attempt:1,status:"done",summary:"Scoped change",commits:[{sha:$sha,subject:"Implement the unit"}],files:[{path:"client/it works",status:"added"}],outside_surface:[],commands:[],acceptance:[{criterion:"Client works",met:true,evidence:"client check"}]}' > "$receipt_dir/iteration.json"
t_status 'failed scoped check' 1 "$gate"
t_contains 'failed command returned to engine' 'client-check' "$T_OUT"
t_eq 'durable stdout matches the failing command' client-check "$(jq -r '.metadata["bf.gate_stdout"] | split("\n") | .[1]' "$T_SCRATCH/gate-record.json")"
t_status 'durable stderr matches the failure delivered to the agent' 0 jq -e '.metadata["bf.gate_stderr"]|contains("failed (exit 1)")' "$T_SCRATCH/gate-record.json"
t_not_contains 'whole rig skipped' 'global-check' "$T_OUT"
t_eq 'unit remains open' no "$(if [ -f "$T_SCRATCH/closed" ]; then echo yes; else echo no; fi)"
# A criterion verified by a command the receipt does not show passing.
jq '.acceptance[0].commands=["client-test"]' "$receipt_dir/iteration.json" > "$T_SCRATCH/mapped" && cp -f "$receipt_dir/iteration.json" "$T_SCRATCH/unmapped" && cp -f "$T_SCRATCH/mapped" "$receipt_dir/iteration.json"
t_status 'a mapping to an unlisted command returns to Hand' 1 "$gate"
t_contains 'names the criterion and the command' 'acceptance criterion "Client works" names client-test, which is not in this receipt' "$T_OUT"
jq '.acceptance[0].commands=["final_checks.absent"]' "$T_SCRATCH/unmapped" > "$receipt_dir/iteration.json"
t_status 'a mapping to an undeclared final check returns to Hand' 1 "$gate"
t_contains 'names the final check' 'names final_checks.absent, which the project profile does not declare' "$T_OUT"
cp -f "$T_SCRATCH/unmapped" "$receipt_dir/iteration.json"
assign '["server/tool"]'
t_status 'missing executable requests infrastructure retry' 75 "$gate"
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
t_status 'unrequested Tester cannot release the unit' 1 /bin/bash "$T_ROOT/lib/unit-gate.sh" verify-tester "$city" widget "$rig" "$base"
t_contains 'per-unit tester decision enforced' 'no Tester assignment' "$T_OUT"
git -C "$tree" checkout -qb other
t_status 'wrong branch' 75 "$gate"
rm -f "$T_SCRATCH/root.json"
t_status 'store unavailable' 75 "$gate"
t_done
