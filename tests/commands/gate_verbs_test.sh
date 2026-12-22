# Contract: `bulletfarm retry-gate` runs a step's gate as gc runs it, whatever
# shell or service the operator started it from, and retry-gate and skip-gate
# read the beads they need together (lib/gate-action.rb). gc is the fake one, on
# PATH: gc passes no GC_BIN to a gate. The panel and MCP start the same verbs.
. "$(dirname "$0")/../helpers.sh"
unset GC_CITY GC_CITY_PATH GC_RIG GC_RIG_ROOT GC_BIN GC_HOME GC_PACK_DIR BULLETFARM_RIG BULLETFARM_RIG_DIR BULLETFARM_CITY_DIR BF_GATE_STARTED
t_scratch
S="$T_SCRATCH"; city="$S/city"; rig="$S/rig"; base="$S/trees"; db="$S/beads.json"
mkdir -p "$city/.gc" "$S/bin" "$S/operator"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
git init -q "$rig"
for name in jq ruby; do ln -s "$(type -P "$name")" "$S/bin/$name"; done
cat > "$S/bin/gc" <<FAKE
#!/bin/bash
printf '%s\n' "\$*" >> "$S/calls"
export BF_FIXTURE_DB="$db"
exec "$T_ROOT/tests/fixtures/pipeline/gc" "\$@"
FAKE
printf '#!/bin/sh\necho made\n' > "$S/operator/widget-gen"
# The receipt checker the installed gates name, which refuses every receipt and
# tells what the gate can see.
cat > "$S/checker" <<FAKE
#!/bin/bash
{ env; echo "cwd=\$PWD"; echo "group=\$(ps -o pgid= -p \$\$ | tr -d ' ')"; command -v widget-gen; } > "$S/seen"
exit 1
FAKE
chmod +x "$S/bin/gc" "$S/operator/widget-gen" "$S/checker"
export PATH="$S/bin:$PATH"
install() { BULLETFARM_CC_BIN="$S/checker" /bin/bash "$T_ROOT/lib/$1" install "$city" demo "$rig" "$base" "${@:2}"; }
solo_gate="$(install final-gate.sh demo-run solo)" && unit_gate="$(install unit-gate.sh)" || exit 1

# A direct run whose Solo closed attempt 1, and a unit whose Hand did.
jq -n --arg solo "$solo_gate" --arg unit "$unit_gate" '
  def step($root; $id; $step; $script; $extra):
    {id: $id, status: "open", metadata: {"gc.kind": "ralph", "gc.check_mode": "exec", "gc.root_bead_id": $root, "gc.step_id": $step, "gc.check_path": $script},
     dependencies: [{id: "\($id)-1", dependency_type: "blocks", metadata: {"gc.logical_bead_id": $id, "gc.attempt": "1"}}]},
    {id: "\($id)-1", status: "closed", metadata: ({"gc.root_bead_id": $root, "gc.logical_bead_id": $id, "gc.step_id": $step, "gc.attempt": "1"} + $extra)};
  [{id: "demo-run", issue_type: "convoy", status: "open", metadata: {"bf.flow": "direct", "bf.rig": "demo", "bf.build_workflow": "wf"}},
   {id: "wf", status: "open", metadata: {"gc.kind": "workflow", "gc.var.run_id": "demo-run", "gc.formula_name": "bulletfarm-direct"}},
   step("wf"; "solo"; "solo"; $solo; {"bf.role": "solo", "bf.run_id": "demo-run"}),
   {id: "demo-left", status: "open", metadata: {"bf.run_id": "demo-run", "bf.unit_id": "left"}},
   {id: "wf-left", status: "open", metadata: {"gc.kind": "workflow", "gc.drain_member_id": "demo-left", "gc.formula_name": "bulletfarm-unit"}},
   step("wf-left"; "hand"; "implement"; $unit; {})] | INDEX(.id)' > "$db"

# The operator's shell: a tool gates do not find, tokens, and variables meant
# for another store and another control center.
bf() {
  : > "$S/calls"
  env PATH="$S/operator:$PATH" GH_TOKEN=shell-token PROJECT_SETTING=on GC_SEEN=on BEADS_DIR=/elsewhere/.beads \
    BULLETFARM_CC_BIN=/elsewhere/bulletfarm-cc "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo "$@"
}
shows() { grep -c ' bd show ' "$S/calls"; }
seen() { grep -c "^$1\$" "$S/seen"; }

t_status 'retry the gate' 0 bf retry-gate demo-run solo-1 --operator fixture --json
t_eq 'the same attempt is refused again' '1/fail/fixture' "$(jq -r '"\(.attempt)/\(.outcome)/\(.operator)"' <<< "$T_OUT")"
t_eq 'a tool only the shell has is not found' 0 "$(seen '.*widget-gen')"
t_not_contains 'its folder is not on the PATH' "$S/operator" "$(grep '^PATH=' "$S/seen")"
t_contains 'the recorded PATH is' "$S/bin:" "$(grep '^PATH=' "$S/seen")"
for line in "HOME=$city" "GC_HOME=$HOME/.gc" "GC_CITY=$city" "GC_CITY_PATH=$city" "BEADS_DIR=$rig/.beads" "GC_STORE_PATH=$rig" \
  GC_BEAD_ID=solo-1 GC_ITERATION=1 "BULLETFARM_CC_BIN=$S/checker" "cwd=$rig"; do
  t_eq "the gate has $line" 1 "$(seen "$line")"
done
for name in GH_TOKEN PROJECT_SETTING GC_SEEN GC_WORK_DIR BF_GATE_ROOT BF_GATE_STARTED; do
  t_eq "the gate has no $name" 0 "$(seen "$name=.*")"
done
t_eq 'it runs in a session of its own' 0 "$(seen "group=$(ps -o pgid= -p $$ | tr -d ' ')")"
t_eq 'the attempt keeps the output' 1 "$(jq -r '."solo-1-gate".metadata["bf.gate_exit"]' "$db")"
# The run and the attempt, their workflow and control, then all of them again
# under the lock; the fourth is the gate's own. Two lists and two records.
t_eq 'bd show calls of a retry' 4 "$(shows)"
t_eq 'bd calls of a retry' 8 "$(grep -c . "$S/calls")"

# The step's directory, when it has one, is where gc starts the gate.
jq --arg dir "$S/operator" '.solo.metadata["gc.work_dir"] = $dir' "$db" > "$S/db" && mv -f "$S/db" "$db"
t_status 'a step with a directory of its own' 0 bf retry-gate demo-run solo-1 --json
t_eq 'runs its gate there' "1 1" "$(seen "cwd=$S/operator") $(seen "GC_WORK_DIR=$S/operator")"

# A unit's gate: one bead more, its assignment. The unit has no checkout here.
t_status "retry a unit's gate" 0 bf retry-gate demo-run hand-1 --json
t_eq 'it cannot run without a checkout' error "$(jq -r .outcome <<< "$T_OUT")"
t_eq "bd show calls, three of them the gate's own" 7 "$(shows)"

t_status 'skip the gate' 0 bf skip-gate demo-run solo-1 --operator fixture --reason 'A known outage' --json
t_eq 'bd show calls of a skip' 3 "$(shows)"
t_eq 'bd calls of a skip' 8 "$(grep -c . "$S/calls")"
t_eq 'the step is over' 'closed/skipped' "$(jq -r '.solo | "\(.status)/\(.metadata["gc.outcome"])"' "$db")"
t_status 'skip it again' 0 bf skip-gate demo-run solo-1 --operator other --reason Again --json
t_eq 'the first decision stays' 'fixture/A known outage' "$(jq -r '"\(.operator)/\(.reason)"' <<< "$T_OUT")"
t_eq 'recorded once' 1 "$(jq '[.[] | select(.metadata["bf.operator_action"] == "skip")] | length' "$db")"

rm -f "$unit_gate"
t_status 'a gate script that is gone' 1 bf retry-gate demo-run hand-1 --json
t_contains 'is named' "the installed gate script is missing: $unit_gate" "$T_OUT"
t_done
