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
jq -n --arg sha "$head_sha" '{receipt:"bulletfarm/review-triage/v1",review_id:"r1",head_sha:$sha,status:"done",
  risk:"trivial",tier:"cheap",lanes:[{lane:"docs",reason:"Changed the installation instructions."}]}' > "$r"
t_status "small review uses one cheap lane" 0 ruby "$triage" check "$r" r1 "$head_sha"
t_status "receipt is bound to its change" 1 ruby "$triage" check "$r" other "$head_sha"
for mutation in '.tier="strong"' '.lanes+=.lanes' '.lanes[0].lane="custom"' '.lanes[0].reason=" "'; do
  jq "$mutation" "$r" > "$r.changed"
  t_status "refuses invalid triage: $mutation" 1 ruby "$triage" check "$r.changed" r1 "$head_sha"
done
jq '.risk="high"|.tier="strong"|.lanes+=[{lane:"correctness",reason:"Default behavior changed."}]' "$r" > "$r.changed"
t_status "higher-risk review may select multiple strong lanes" 0 ruby "$triage" check "$r.changed" r1 "$head_sha"
jq 'del(.risk,.tier,.lanes)|.status="blocked"|.blocked_reason="Pinned diff is missing."' "$r" > "$r.changed"
t_status "blocked triage identifies a reason" 0 ruby "$triage" check "$r.changed" r1 "$head_sha"
t_done
