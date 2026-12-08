. "$(dirname "$0")/../helpers.sh"
t_scratch
export BULLETFARM_CC_BIN="$T_SCRATCH/cc"
mkdir -p "$T_SCRATCH/city/.gc" "$T_SCRATCH/rig"
touch "$T_SCRATCH/city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$T_SCRATCH/rig" > "$T_SCRATCH/city/.gc/site.toml"
# The fake run reader records its arguments and answers as the control center
# does: a run whose workflow step failed carries the failed step as its state.
cat > "$BULLETFARM_CC_BIN" <<FAKE
#!/bin/bash
printf '%s\n' "\$*" > "$T_SCRATCH/args"
case " \$* " in
  *" --finished "*) printf '%s\n' '{"runs":[{"id":"demo-d7w","title":"Export","status":"closed","kind":"feature","progress":{"closed":0,"total":0},"source":"specs/export","nextAction":{"state":"blocked","currentStep":"Run aborted","waitingFor":"Nothing; abort was recorded","advanceBy":"Operator"}}]}' ;;
  *) printf '%s\n' '{"runs":[{"id":"demo-cnu","title":"Status filter","status":"open","kind":"feature","progress":{"closed":1,"total":1},"source":"specs/status-filter","nextAction":{"state":"blocked","currentStep":"Integrate failed","waitingFor":"The integrate step failed after 3 of 3 attempts; the run shows the gate error","advanceBy":"Operator","failure":{"step":"integrate","attempts":3,"maxAttempts":3,"error":""}}},{"id":"demo-6qa","title":"Search","status":"open","kind":"feature","progress":{"closed":0,"total":1},"source":"specs/search","nextAction":{"state":"waiting","currentStep":"Gate decision","waitingFor":"Operator decision on the test gate for unit search-index, which stopped at attempt 1","advanceBy":"Operator: retry or skip the gate","pendingGate":{"id":"it-1","step":"test","unit":"search-index","attempt":1,"status":"closed","controlId":"it-1"}}},{"id":"demo-old","title":"Older run","status":"open","progress":{"closed":0,"total":0}}]}' ;;
esac
FAKE
chmod +x "$BULLETFARM_CC_BIN"
bf() { "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo "$@"; }

t_status 'status lists active runs' 0 bf status
t_contains 'state column' $'RUN\tTYPE\tSTATE\tPROGRESS\tSOURCE\tTITLE' "$T_OUT"
t_contains 'failed step as the state' $'demo-cnu\tfeature\tIntegrate failed\t1/1\tspecs/status-filter\tStatus filter' "$T_OUT"
t_contains 'gate waiting for the operator as the state' $'demo-6qa\tfeature\tGate decision\t0/1\tspecs/search\tSearch' "$T_OUT"
t_not_contains 'not shown as implementing' 'Implementing' "$T_OUT"
t_contains 'legacy run without next action' $'demo-old\tlegacy\topen\t0/0\tunrecorded\tOlder run' "$T_OUT"
t_not_contains 'active read' '--finished' "$(cat "$T_SCRATCH/args")"

t_status 'status --finished lists the Harvest' 0 bf status --finished
t_contains 'finished read' '--finished' "$(cat "$T_SCRATCH/args")"
t_contains 'aborted run' $'demo-d7w\tfeature\tRun aborted\t0/0\tspecs/export\tExport' "$T_OUT"

t_status 'status --finished --json passes the list through' 0 bf status --finished --json
t_contains 'json list' '"currentStep":"Run aborted"' "$T_OUT"

t_status 'finished and features-only do not combine' 2 bf status --finished --features-only
t_done
