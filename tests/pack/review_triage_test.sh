# Contract: Code Review triage uses the confirmed profile's surface globs and
# produces a review plan bound to the observed head, ready for routing.
. "$(dirname "$0")/../helpers.sh"
t_scratch
triage="$T_ROOT/agents/review-triage/triage.rb"
cat > "$T_SCRATCH/changes" <<'JSON'
[{"path":"guide/team/start","old_path":"src/old"},{"path":"misc","old_path":"misc"}]
JSON
summary="$(printf '%s' '{"surfaces":{"guide":["guide/**"],"service":["src/**"]}}' | ruby "$triage" surfaces "$T_SCRATCH/changes")"
t_eq "renames retain both surfaces and unmapped paths" '[{"path":"guide/team/start","surfaces":["guide"]},{"path":"src/old","surfaces":["service"]},{"path":"misc","surfaces":[]}]' "$summary"
head_sha='0123456789abcdef0123456789abcdef01234567'
r="$T_SCRATCH/receipt"
jq -n --arg sha "$head_sha" '{receipt:"bulletfarm/review-triage/v2",review_id:"r1",head_sha:$sha,status:"done",
  risk:"trivial",tier:"cheap",lanes:[{lane:"docs",reason:"Changed the installation instructions."}],contracts:[]}' > "$r"
t_status "small review uses one cheap lane" 0 ruby "$triage" check "$r" r1 "$head_sha"
t_status "receipt is bound to its change" 1 ruby "$triage" check "$r" other "$head_sha"
for mutation in '.tier="strong"' '.lanes+=.lanes' '.lanes[0].lane="custom"' '.lanes[0].reason=" "' \
  'del(.contracts)' '.contracts={}' '.receipt="bulletfarm/review-triage/v1"'; do
  jq "$mutation" "$r" > "$r.changed"
  t_status "refuses invalid triage: $mutation" 1 ruby "$triage" check "$r.changed" r1 "$head_sha"
done
jq '.risk="high"|.tier="strong"|.lanes+=[{lane:"correctness",reason:"Default behavior changed."}]' "$r" > "$r.changed"
t_status "higher-risk review may select multiple strong lanes" 0 ruby "$triage" check "$r.changed" r1 "$head_sha"
jq 'del(.risk,.tier,.lanes,.contracts)|.status="blocked"|.blocked_reason="Pinned diff is missing."' "$r" > "$r.changed"
t_status "blocked triage identifies a reason" 0 ruby "$triage" check "$r.changed" r1 "$head_sha"
jq '.contracts=[]' "$r.changed" > "$r.blocked"
t_status "blocked triage records no contracts" 1 ruby "$triage" check "$r.blocked" r1 "$head_sha"

# A message or API contract between components puts both ends' error paths
# in the correctness lane's scope, whatever else triage selected.
jq '.risk="ordinary"|.tier="standard"|.lanes=[{lane:"concurrency-data",reason:"Delivery is retried."}]
  |.contracts=[{kind:"message",producer:"orders/outbox/send",consumer:"ledger/ingest/handler",
  change:"Adds the OrderCancelled event and its handler."}]' "$r" > "$r.contract"
t_status "a changed contract without correctness is refused" 1 ruby "$triage" check "$r.contract" r1 "$head_sha"
t_contains "the refusal names the lane to add" 'correctness lane' "$T_OUT"
jq '.lanes+=[{lane:"correctness",reason:"Both ends of the new event."}]' "$r.contract" > "$r.covered"
t_status "a changed contract with correctness passes" 0 ruby "$triage" check "$r.covered" r1 "$head_sha"
jq '.risk="trivial"|.tier="cheap"|.lanes=[{lane:"correctness",reason:"One status code of an API changed."}]
  |.contracts[0].kind="api"' "$r.contract" > "$r.changed"
t_status "a small API contract change fits one cheap correctness lane" 0 ruby "$triage" check "$r.changed" r1 "$head_sha"
for mutation in '.contracts[0].kind="queue"' '.contracts[0].consumer=" "' 'del(.contracts[0].change)' \
  '.contracts[0].extra="x"' '.contracts=["ledger"]' '.contracts=[range(21) as $i | .contracts[0]]'; do
  jq "$mutation" "$r.covered" > "$r.changed"
  t_status "refuses invalid contract: $mutation" 1 ruby "$triage" check "$r.changed" r1 "$head_sha"
done
schema="$T_ROOT/agents/review-triage/receipt.schema.json"
t_eq "schema states the correctness rule the checker enforces" '"correctness"' \
  "$(jq -c '.allOf[] | select(.if.properties.contracts) | .then.properties.lanes.contains.properties.lane.const' "$schema")"
t_eq "a done receipt must list contracts" 'true' "$(jq '.oneOf[0].required | index("contracts") != null' "$schema")"
t_done
