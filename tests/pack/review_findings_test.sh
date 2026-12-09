# Contract: every posted candidate is a complete evidence-backed record
# bound to one selected lane, immutable head and intake bead.
. "$(dirname "$0")/../helpers.sh"
t_scratch
checker="$T_ROOT/agents/reviewer/check.rb"
head_sha='0123456789abcdef0123456789abcdef01234567'
r="$T_SCRATCH/receipt"
jq -n --arg sha "$head_sha" '{receipt:"bulletfarm/review-findings/v1",review_id:"r1",head_sha:$sha,lane:"correctness",status:"done",
  findings:[{file:"service/check",line:12,side:"new",severity:"high",claim:"The empty case no longer works.",impact:"Empty requests receive a failure instead of their documented result.",evidence:"The changed return at line 12 is used unconditionally by the empty case.",suggested_fix:"Restore the empty result."}]}' > "$r"
check() { ruby "$checker" "$1" r1 "$head_sha" correctness; }
t_status 'complete finding' 0 check "$r"
jq '.lane="security"' "$r" > "$r.security"
t_status 'Security Reviewer receipt binds impact to the pinned revision' 0 ruby "$checker" "$r.security" r1 "$head_sha" security
for mutation in 'del(.findings[0].evidence)' '.findings[0].evidence=" "' 'del(.findings[0].impact)' '.findings[0].impact=" "' '.findings[0].file="../outside"' '.findings[0].line=0' '.findings[0].severity="unknown"' '.lane="tests"' '.head_sha="bad"' '.findings[0].extra=true'; do
  jq "$mutation" "$r" > "$r.changed"
  t_status "refuses $mutation" 1 check "$r.changed"
done
jq '.findings=[]' "$r" > "$r.changed"
t_status "no findings is complete" 0 check "$r.changed"
jq 'del(.findings)|.status="blocked"|.blocked_reason="Missing checkout."' "$r" > "$r.changed"
t_status "valid blocked receipt" 0 check "$r.changed"
if command -v gc >/dev/null 2>&1 && [ "${BF_TEST_GC:-1}" != 0 ]; then
  git init -q "$T_SCRATCH/rig"
  "$T_ROOT/city/create.sh" --render-only --city "$T_SCRATCH/city" --rig-name demo --rig-path "$T_SCRATCH/rig" >/dev/null || exit 1
  for role in reviewer reviewer-cheap reviewer-strong reviewer-security reviewer-security-cheap reviewer-security-strong; do
    t_status "render $role" 0 gc --city "$T_SCRATCH/city" prime --strict "demo/bulletfarm.$role"
    t_contains "shared evidence protocol reaches $role" 'Code Review protocol' "$T_OUT"
    t_contains "project rules reach $role" 'Rig instructions for this assignment' "$T_OUT"
    t_contains "triage's contracts reach $role" 'Its
`contracts` list names the message and API contracts' "$T_OUT"
  done
  t_status "render review-triage" 0 gc --city "$T_SCRATCH/city" prime --strict "demo/bulletfarm.review-triage"
  t_contains "triage lists contracts between components" 'Record each as a `contracts`' "$T_OUT"
  for role in reviewer-security reviewer-security-cheap reviewer-security-strong; do
    gc --city "$T_SCRATCH/city" prime --strict "demo/bulletfarm.$role" > "$T_SCRATCH/security-prompt" || exit 1
    t_contains "$role is a dedicated independent reviewer" 'independent of the change author' "$(cat "$T_SCRATCH/security-prompt")"
    t_contains "$role is restricted to security" 'must be `security`' "$(cat "$T_SCRATCH/security-prompt")"
  done
fi
for lane in $(jq -r '.properties.lane.enum[]' "$T_ROOT/agents/reviewer/receipt.schema.json"); do
  t_status "$lane has review instructions" 0 test -s "$T_ROOT/agents/reviewer/lanes/$lane.md"
done
# The lane a changed contract requires reviews both ends' failure handling.
correctness="$(cat "$T_ROOT/agents/reviewer/lanes/correctness.md")"
for needle in 'triage `contracts` list' 'read both ends' 'unknown or unsupported message type' \
  'fallback, default or catch-all branch' 'retry later, give up' 'not idempotent'; do
  t_contains "correctness lane covers contracts between components: $needle" "$needle" "$correctness"
done
t_done
