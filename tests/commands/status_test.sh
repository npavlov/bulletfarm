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
printf '%s\n' "\$*" >> "$T_SCRATCH/args"
case " \$* " in
  *" --finished "*) printf '%s\n' '{"runs":[{"id":"demo-d7w","title":"Export","status":"closed","kind":"feature","progress":{"closed":0,"total":0},"source":"specs/export","nextAction":{"state":"blocked","currentStep":"Run aborted","waitingFor":"Nothing; abort was recorded","advanceBy":"Operator"}}]}' ;;
  *) printf '%s\n' '{"runs":[{"id":"demo-cnu","title":"Status filter","status":"open","kind":"feature","progress":{"closed":1,"total":1},"source":"specs/status-filter","nextAction":{"state":"blocked","currentStep":"Integrate failed","waitingFor":"The integrate step failed after 3 of 3 attempts; the run shows the gate error","advanceBy":"Operator","failure":{"step":"integrate","attempts":3,"maxAttempts":3,"error":""}}},{"id":"demo-6qa","title":"Search","status":"open","kind":"feature","progress":{"closed":0,"total":1},"source":"specs/search","nextAction":{"state":"waiting","currentStep":"Gate decision","waitingFor":"Operator decision on the test gate for unit search-index, which stopped at attempt 1","advanceBy":"Operator: retry or skip the gate","pendingGate":{"id":"it-1","step":"test","unit":"search-index","attempt":1,"status":"closed","controlId":"it-1"}}},{"id":"demo-old","title":"Older run","status":"open","progress":{"closed":0,"total":0}},'\
'{"id":"demo-blk","title":"Theme","status":"open","kind":"feature","progress":{"closed":0,"total":2},"nextAction":{"state":"blocked","currentStep":"Blocked unit theme-toggle"}},'\
'{"id":"demo-ask","title":"Ask","status":"open","kind":"feature","progress":{"closed":0,"total":0},"nextAction":{"state":"waiting","currentStep":"Clarifying questions"}},'\
'{"id":"demo-apr","title":"Approve","status":"open","kind":"feature","progress":{"closed":0,"total":0},"nextAction":{"state":"waiting","currentStep":"Design approval"}},'\
'{"id":"demo-que","title":"Queue","status":"open","kind":"feature","progress":{"closed":0,"total":0},"nextAction":{"state":"waiting","currentStep":"Queuing"}},'\
'{"id":"demo-qab","title":"Manual QA: Export","status":"open","kind":"qa","progress":{"closed":0,"total":0},"nextAction":{"state":"blocked","currentStep":"Manual QA Blocked"}},'\
'{"id":"demo-rvw","title":"example/widgets #9","status":"open","kind":"review","progress":{"closed":0,"total":0},"nextAction":{"state":"waiting","currentStep":"Code Review workflow"}},'\
'{"id":"demo-rvp","title":"example/widgets #8","status":"open","kind":"review","progress":{"closed":0,"total":0},"nextAction":{"state":"done","currentStep":"Code Review Pass"}}]}' ;;
esac
FAKE
chmod +x "$BULLETFARM_CC_BIN"
bf() { "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo "$@"; }

t_status 'status lists active runs' 0 bf status
t_contains 'panel columns' $'RUN\tTYPE\tSTATE\tWAITING FOR\tPROGRESS\tSOURCE\tTITLE' "$T_OUT"
# The panel's Runs list words (bf-3qx.1.49), not the server's step sentences.
t_contains 'failed step' $'demo-cnu\tFeature\tStep failed\tYou: fix the failed step\t1/1\tspecs/status-filter\tStatus filter' "$T_OUT"
t_contains 'gate waiting for the operator' $'demo-6qa\tFeature\tGate decision\tYou: gate decision\t0/1\tspecs/search\tSearch' "$T_OUT"
t_not_contains 'not shown as implementing' 'Implementing' "$T_OUT"
t_not_contains 'no step sentence as a state' 'Integrate failed' "$T_OUT"
t_contains 'legacy run without next action' $'demo-old\tLegacy run\tOpen\tGas City\t0/0\tunrecorded\tOlder run' "$T_OUT"
t_contains 'blocked unit' $'demo-blk\tFeature\tBlocked\tYou: resolve the block' "$T_OUT"
t_contains 'clarifying questions' $'demo-ask\tFeature\tAwaiting answers\tYou: answer questions' "$T_OUT"
t_contains 'design approval' $'demo-apr\tFeature\tAwaiting approval\tYou: approve design' "$T_OUT"
t_contains 'queued' $'demo-que\tFeature\tQueued\tGas City: queued' "$T_OUT"
t_contains 'blocked AI Manual QA' $'demo-qab\tAI Manual QA\tBlocked' "$T_OUT"
t_contains 'review in progress' $'demo-rvw\tCode Review\tReviewing\tReviewers' "$T_OUT"
t_not_contains 'a passed review is not active' 'demo-rvp' "$T_OUT"
t_not_contains 'active read' '--finished' "$(cat "$T_SCRATCH/args")"
t_status 'status --json leaves finished runs out' 0 bf status --json
t_eq 'json active runs' 'demo-cnu demo-6qa demo-old demo-blk demo-ask demo-apr demo-que demo-qab demo-rvw' "$(jq -r '[.runs[].id] | join(" ")' <<< "$T_OUT")"
rm -f "$T_SCRATCH/args"

t_status 'status --finished lists the Harvest' 0 bf status --finished
t_contains 'finished read' '--finished' "$(cat "$T_SCRATCH/args")"
t_contains 'aborted run' $'demo-d7w\tFeature\tAborted\tNobody: finished\t0/0\tspecs/export\tExport' "$T_OUT"
t_contains 'a passed review still open is in the Harvest' $'demo-rvp\tCode Review\tFinished\tNobody: finished' "$T_OUT"
t_not_contains 'active runs stay out of the Harvest' 'demo-cnu' "$T_OUT"

t_status 'status --finished --json passes the list through' 0 bf status --finished --json
t_contains 'json list' '"currentStep":"Run aborted"' "$T_OUT"
t_eq 'json Harvest adds the settled review' 'demo-d7w demo-rvp' "$(jq -r '[.runs[].id] | join(" ")' <<< "$T_OUT")"

t_status 'finished and features-only do not combine' 2 bf status --finished --features-only
t_done
