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
sweep() { "$T_ROOT/bin/bulletfarm" --city "$city" review-sweep review-demo; }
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
t_contains 'identifies workflow' '#7 -> demo-root-demo-1' "$T_OUT"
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
t_done
