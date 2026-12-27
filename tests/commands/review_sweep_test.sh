# The scheduled entry point uses real order/forge readers and a local rig store fake.
. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"
mkdir -p "$city/.gc" "$city/orders" "$T_SCRATCH/bin" "$T_SCRATCH/calls"
: > "$city/city.toml"
printf '%s\n' '[[rig]]' 'name = "demo"' 'path = "/example/rig"' > "$city/.gc/site.toml"
export GC_BIN="$T_ROOT/tests/fixtures/sweep/gc.rb" BF_SWEEP_STATE="$T_SCRATCH/beads"
export BF_FAKE_DIR="$T_ROOT/tests/fixtures/forge/github" BF_FAKE_STATE="$T_SCRATCH/calls" BF_FAKE_SCENARIO=""
ln -s "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "$T_SCRATCH/bin/gh"
export PATH="$T_SCRATCH/bin:$PATH"
sweep() {
  # Each recorded GraphQL listing starts with its first page.
  rm -f "$BF_FAKE_STATE"/seq.*
  "$T_ROOT/bin/bulletfarm" --city "$city" review-sweep review-demo
}
file="$city/orders/review-demo.toml"
cat > "$file" <<'TOML'
[order]
trigger = "cooldown"
interval = "5m"
exec = "gc bulletfarm review-sweep review-demo"
enabled = true
[review]
forge = "github"
repository = "example-org/widgets"
[review.filters]
authors = ["ALICE-DEV"]
labels_include = ["unrelated", "ENHANCEMENT"]
labels_exclude = ["skip"]
target_branches = ["m?in"]
max_changed_lines = 10
paths = ["docs/fetc[h].md"]
[review.caps]
max_parallel_reviews = 1
max_reviews_per_sweep = 1
TOML
t_status 'first sweep starts only eligible review, including old renamed path' 0 sweep
t_contains 'names the review run, not its workflow root' '#7 -> demo-1' "$T_OUT"
gate_script="$(cat "$city/.gc/bulletfarm/review-gates/demo.sh")"
t_contains 'the gate takes ruby from PATH, not from a versioned path' 'exec ruby --disable-gems ' "$gate_script"
t_contains 'the gate names this city and rig' "$city demo" "$gate_script"
t_status 'immutable source snapshot' 0 jq -e '.sources[0].metadata | .["bf.change_number"] == 7 and .["bf.mode"] == "report" and .["bf.head_sha"] == "3f1c2b7e9a0d4c5b6e7f8a9b0c1d2e3f4a5b6c7d" and .["bf.reviewed_label"] == "ai-reviewed"' "$BF_SWEEP_STATE"
cp -f "$BF_FAKE_STATE/calls" "$T_SCRATCH/before"
t_status 'next sweep respects active limit' 0 sweep
t_status 'no forge read at parallel limit' 0 cmp "$BF_FAKE_STATE/calls" "$T_SCRATCH/before"
jq '.roots[0].status="closed" | .roots[0].metadata["gc.outcome"]="pass"' "$BF_SWEEP_STATE" > "$T_SCRATCH/done"
mv -f "$T_SCRATCH/done" "$BF_SWEEP_STATE"
t_status 'gate success in report mode skips a second review' 0 sweep
t_contains 'none launched' 'started 0' "$T_OUT"
t_status 'review success recorded in beads' 0 jq -e '.sources | length == 1 and .[0].metadata["bf.review_outcome"] == "pass"' "$BF_SWEEP_STATE"
t_not_contains 'metadata filters run before changed-paths' '/pulls/8/files' "$(cat "$BF_FAKE_STATE/calls")"
t_not_contains 'sweep never writes forge labels' '/labels' "$(cat "$BF_FAKE_STATE/calls")"
t_status 'order can be disabled' 0 "$T_ROOT/bin/bulletfarm" --city "$city" order disable review-demo
t_status 'disabled order skipped' 0 sweep
t_contains 'disabled result' 'disabled' "$T_OUT"
# Failed review roots are retried, while successful listings alone do not
# reset the streak. A confirmed failed dispatch also counts.
rm -f "$BF_SWEEP_STATE"
"$T_ROOT/bin/bulletfarm" --city "$city" order enable review-demo || exit 1
sed 's/max_parallel_reviews = 1/max_parallel_reviews = 1\
pause_after_failures = 2/' "$file" > "$T_SCRATCH/caps"
"$T_ROOT/bin/bulletfarm" --city "$city" order edit review-demo --file "$T_SCRATCH/caps" || exit 1
t_status 'successful dispatch of first attempt' 0 sweep
jq '.roots[0].status="closed" | .roots[0].metadata["gc.outcome"]="fail"' "$BF_SWEEP_STATE" > "$T_SCRATCH/fail"
mv -f "$T_SCRATCH/fail" "$BF_SWEEP_STATE"
export BF_SWEEP_COOK_FAIL=1
t_status 'failed root retries next sweep; confirmed second failure pauses' 0 sweep
t_contains 'pause explains reason' '2 consecutive review failures' "$T_OUT"
orders="$("$T_ROOT/bin/bulletfarm" --city "$city" order list --json)"
t_eq 'pause is visible to the panel even though order is disabled' 'false/2 consecutive review failures' \
  "$(echo "$orders" | jq -r '.orders[0] | "\(.enabled)/\(.pause_reason)"')"
t_status 'skips an automatically paused watch' 0 sweep
unset BF_SWEEP_COOK_FAIL
t_status 'resume' 0 "$T_ROOT/bin/bulletfarm" --city "$city" order enable review-demo
t_status 'resume resets failure streak' 0 sweep
t_contains 'resume dispatches again' 'started 1' "$T_OUT"
t_eq 'resume clears the banner reason' '' "$("$T_ROOT/bin/bulletfarm" --city "$city" order list --json | jq -r '.orders[0].pause_reason // empty')"
# An order with a zero threshold retries indefinitely.
sed 's/pause_after_failures = 2/pause_after_failures = 0/' "$file" > "$T_SCRATCH/no-pause.toml"
"$T_ROOT/bin/bulletfarm" --city "$city" order edit review-demo --file "$T_SCRATCH/no-pause.toml" || exit 1
jq '(.roots[] | select(.status == "open")) |= (.status="closed" | .metadata["gc.outcome"]="fail")' "$BF_SWEEP_STATE" > "$T_SCRATCH/fail"
mv -f "$T_SCRATCH/fail" "$BF_SWEEP_STATE"
export BF_SWEEP_COOK_FAIL=1
t_status 'disabled failure threshold still reports dispatch failure' 1 sweep
t_eq 'zero threshold keeps watch enabled' true "$("$T_ROOT/bin/bulletfarm" --city "$city" order list --json | jq -r '.orders[0].enabled')"
# Direct requests and previews share the cap and immutable intake.
unset BF_SWEEP_COOK_FAIL
export BF_SWEEP_STATE="$T_SCRATCH/manual-beads"
"$T_ROOT/bin/bulletfarm" --city "$city" order enable review-demo || exit 1
manual() { "$T_ROOT/bin/bulletfarm" --city "$city" review --json "$@"; }
export BF_FAKE_STATE="$T_SCRATCH/manual-forge"
mkdir -p "$BF_FAKE_STATE"
: > "$BF_FAKE_STATE/calls"
t_status 'dry run reports eligible order changes' 0 manual --dry-run --order review-demo
t_eq 'preview contains filtered PR only' 7 "$(printf '%s' "$T_OUT" | jq -r '.changes | map(.number) | join(",")')"
t_eq 'preview says that a report order posts no findings' false "$(printf '%s' "$T_OUT" | jq -r .postsFindings)"
t_status 'preview does not create any intake' 0 jq -e '.sources|length==0' "$BF_SWEEP_STATE"
# The wizard's Verify step previews settings that are not saved yet.
unsaved='{"forge":"github","repository":"example-org/widgets","filters":{"authors":["ALICE-DEV"],"labels_include":["unrelated","ENHANCEMENT"],"labels_exclude":["skip"],"target_branches":["m?in"],"max_changed_lines":10,"paths":["docs/fetc[h].md"]},"caps":{"max_parallel_reviews":1,"max_reviews_per_sweep":1}}'
rm -f "$BF_FAKE_STATE"/seq.*
t_status 'unsaved settings preview the same changes' 0 manual --dry-run --order review-draft --settings "$unsaved"
t_eq 'unsaved preview names the draft and its changes' 'review-draft/preview/7' \
  "$(printf '%s' "$T_OUT" | jq -r '"\(.order)/\(.status)/\(.changes | map(.number) | join(","))"')"
t_eq 'unsaved preview writes no order file' 'review-demo.toml' "$(ls "$city/orders" | tr '\n' ' ' | sed 's/ $//')"
t_status 'unsaved preview creates no intake' 0 jq -e '.sources|length==0' "$BF_SWEEP_STATE"
rm -f "$BF_FAKE_STATE"/seq.*
t_status 'the text preview says where findings go' 0 "$T_ROOT/bin/bulletfarm" --city "$city" review --order review-draft --settings "$unsaved" --dry-run
t_contains 'only recorded without mode post' 'Findings: only recorded, nothing is posted on the change' "$T_OUT"
t_status 'invalid unsaved settings are a usage error' 2 manual --dry-run --settings '{"forge":"github","repository":"not-a-repository"}'
t_contains 'the checker names the field' 'repository' "$T_OUT"
t_status 'settings preview only' 2 manual --settings "$unsaved" --order review-demo 7
"$T_ROOT/bin/bulletfarm" --city "$city" order disable review-demo || exit 1
t_status 'manual URL dispatch uses its watch even off schedule' 0 manual https://github.com/example-org/widgets/pull/7
t_eq 'started exact change' started "$(printf '%s' "$T_OUT" | jq -r '.status')"
# The run every surface opens is the review bead, never gc's workflow root.
t_eq 'start returns the review run id' 'demo-1/demo-root-demo-1' \
  "$(printf '%s' "$T_OUT" | jq -r '.changes[0] | "\(.runId)/\(.workflowId)"')"
t_status 'request for an active review refuses' 0 manual https://github.com/example-org/widgets/pull/7
t_eq 'refusal names the active run' 'skipped/demo-1/true/true' \
  "$(printf '%s' "$T_OUT" | jq -r '"\(.status)/\(.existing.runId)/\(.existing.active)/\(.existing.sameHead)"')"
t_contains 'refusal says the run is active' 'run demo-1 is active at the same head' "$(printf '%s' "$T_OUT" | jq -r '.reason')"
t_status 'force still respects the active review' 0 manual --order review-demo --force 7
t_eq 'second active request skipped' skipped/demo-1 "$(printf '%s' "$T_OUT" | jq -r '"\(.status)/\(.existing.runId)"')"
t_eq 'no second intake while one is active' 1 "$(jq '.sources|length' "$BF_SWEEP_STATE")"
jq '.roots[0].status="closed" | .roots[0].metadata["gc.outcome"]="pass"' "$BF_SWEEP_STATE" > "$T_SCRATCH/done"
mv -f "$T_SCRATCH/done" "$BF_SWEEP_STATE"
t_status 'prior success skipped' 0 manual --order review-demo 7
t_eq 'prior success names the finished run of the same head' 'skipped/demo-1/false/true/pass' \
  "$(printf '%s' "$T_OUT" | jq -r '"\(.status)/\(.existing.runId)/\(.existing.active)/\(.existing.sameHead)/\(.existing.outcome)"')"
t_contains 'finished refusal says so and offers force' 'at head 3f1c2b7e9a0d was already reviewed: run demo-1 finished at ' "$(printf '%s' "$T_OUT" | jq -r '.reason')"
t_contains 'finished refusal offers force' 'Use force for another review of the same head.' "$(printf '%s' "$T_OUT" | jq -r '.reason')"
t_status 'the text refusal names the run' 0 "$T_ROOT/bin/bulletfarm" --city "$city" review --order review-demo 7
t_contains 'text names the existing run' 'Existing run: demo-1' "$T_OUT"
jq '.sources[0].metadata["bf.head_sha"]="0000000000000000000000000000000000000001"' "$BF_SWEEP_STATE" > "$T_SCRATCH/older"
cp -f "$BF_SWEEP_STATE" "$T_SCRATCH/same-head"
mv -f "$T_SCRATCH/older" "$BF_SWEEP_STATE"
t_status 'a review of an earlier head still needs force' 0 manual --order review-demo 7
t_eq 'earlier-head refusal names its run' 'skipped/demo-1/false' \
  "$(printf '%s' "$T_OUT" | jq -r '"\(.status)/\(.existing.runId)/\(.existing.sameHead)"')"
t_contains 'earlier-head refusal says which head' 'already reviewed at an earlier head (head 000000000000): run demo-1' "$(printf '%s' "$T_OUT" | jq -r '.reason')"
mv -f "$T_SCRATCH/same-head" "$BF_SWEEP_STATE"
# A review of an earlier head hands its verified findings to the next one.
cp -f "$BF_SWEEP_STATE" "$T_SCRATCH/reviewed"
rewind() { jq '.sources[0].metadata += {"bf.head_sha":"0000000000000000000000000000000000000001","bf.handoff_digest":"d1"}' "$T_SCRATCH/reviewed" > "$BF_SWEEP_STATE"; }
rewind
t_status 'force reviews a new head' 0 manual --order review-demo --force 7
t_eq 'the review names the earlier one, its head and its findings' 'demo-1/0000000000000000000000000000000000000001/d1' \
  "$(jq -r '.sources[1].metadata | "\(.["bf.previous_review"])/\(.["bf.previous_head"])/\(.["bf.previous_handoff"])"' "$BF_SWEEP_STATE")"
rewind
t_status 'the operator can ask for a full review' 0 manual --order review-demo --force --full 7
t_eq 'it still knows the earlier one, whose findings have threads' 'true/demo-1' \
  "$(jq -r '.sources[1].metadata | "\(.["bf.review_full"])/\(.["bf.previous_review"])"' "$BF_SWEEP_STATE")"
rewind
t_status 'full alone does not repeat a review' 0 manual --order review-demo --full 7
t_eq 'the refusal names the run' skipped/demo-1 "$(printf '%s' "$T_OUT" | jq -r '"\(.status)/\(.existing.runId)"')"
t_status 'full needs a change' 2 manual --order review-demo --full --dry-run
cp -f "$T_SCRATCH/reviewed" "$BF_SWEEP_STATE"
t_status 'force starts a fresh review' 0 manual --order review-demo --force 7
t_eq 'another review of the same head builds on no earlier one' null "$(jq -r '.sources[1].metadata["bf.previous_review"]' "$BF_SWEEP_STATE")"
t_eq 'second intake' 2 "$(jq '.sources|length' "$BF_SWEEP_STATE")"
t_eq 'forced start returns its own run id' started/demo-2 "$(printf '%s' "$T_OUT" | jq -r '"\(.status)/\(.changes[0].runId)"')"
t_status 'numeric change requires watch' 2 manual 7
jq '(.sources[]) |= (.status="closed" | .metadata["bf.review_outcome"]="cancel")' "$BF_SWEEP_STATE" > "$T_SCRATCH/canceled"
mv -f "$T_SCRATCH/canceled" "$BF_SWEEP_STATE"
t_status 'enable watch after cancellation' 0 "$T_ROOT/bin/bulletfarm" --city "$city" order enable review-demo
t_status 'a scheduled sweep skips the canceled head' 0 sweep
t_contains 'same revision stays canceled' 'started 0' "$T_OUT"
t_status 'manual review skips the canceled revision' 0 manual --order review-demo 7
t_eq 'operator gets a skipped result' skipped "$(printf '%s' "$T_OUT" | jq -r '.status')"
t_contains 'cancellation is named with its run' 'was canceled: run demo-' "$(printf '%s' "$T_OUT" | jq -r '.reason')"
jq '(.sources[].metadata["bf.head_sha"])="previous"' "$BF_SWEEP_STATE" > "$T_SCRATCH/previous"
mv -f "$T_SCRATCH/previous" "$BF_SWEEP_STATE"
# Run now: the same sweep, answered as JSON for the control center.
sweep_json() {
  rm -f "$BF_FAKE_STATE"/seq.*
  "$T_ROOT/bin/bulletfarm" --city "$city" review-sweep review-demo --json
}
t_status 'new revision is eligible for review' 0 sweep_json
t_eq 'JSON names the started review and its run' 'started/7/true/Started 1 review.' \
  "$(printf '%s' "$T_OUT" | jq -r '"\(.status)/\(.runs[0].number)/\(.runs[0].runId | length > 0)/\(.message)"')"
t_status 'a second sweep at the parallel limit' 0 sweep_json
t_eq 'JSON says the limit is reached' 'limited/0' "$(printf '%s' "$T_OUT" | jq -r '"\(.status)/\(.runs | length)"')"
"$T_ROOT/bin/bulletfarm" --city "$city" order disable review-demo || exit 1
t_status 'a disabled automation answers JSON' 0 sweep_json
t_eq 'JSON says it is disabled' 'review-demo/disabled' "$(printf '%s' "$T_OUT" | jq -r '"\(.order)/\(.status)"')"
t_done
