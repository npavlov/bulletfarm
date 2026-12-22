. "$(dirname "$0")/../helpers.sh"
t_scratch
w="$T_SCRATCH/review"
mkdir -p "$w/inputs/checkout" "$w/findings"
git -C "$w/inputs/checkout" init -q
printf '%s\n' 'write(row)' 'commit()' > "$w/inputs/checkout/store"
printf '%s\n' 'write(row)' > "$w/inputs/checkout/other"
git -C "$w/inputs/checkout" add store other
git -C "$w/inputs/checkout" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm 'Initial source' || exit 1
head="$(git -C "$w/inputs/checkout" rev-parse HEAD)"
printf '%s\n' 'diff --git a/store b/store' '--- a/store' '+++ b/store' '@@ -1,2 +1,2 @@' '-guard(row)' '+write(row)' ' commit()' > "$w/inputs/diff.patch"
echo '{"lanes":[{"lane":"correctness"},{"lane":"tests"}]}' > "$w/triage.json"
echo '[{"id":"existing-1","body":"Existing discussion about deleting the record."}]' > "$w/discussions.json"
for lane in correctness tests; do
  jq -n --arg lane "$lane" --arg head "$head" '{lane:$lane,review_id:"review-1",head_sha:$head,status:"done", findings:[{file:"store",line:1,side:"new",severity:"high",claim:"write may repeat"}]}' > "$w/findings/$lane.json"
done
checker="$T_ROOT/agents/review-final/check.rb"
digest="$(ruby "$checker" inputs "$w" | jq -er .input_digest)" || exit 1
jq -n --arg head "$head" --arg digest "$digest" '{receipt:"bulletfarm/review-final/v1",review_id:"review-1",head_sha:$head,status:"done",input_digest:$digest,groups:[{sources:["correctness:1","tests:1"],decision:"confirmed",severity:"high",confidence:"high",claim:"A retry can insert the row a second time.",impact:"A retried request creates a duplicate stored row.",suggested_fix:"Guard duplicate writes.",reason:"The retry reaches the write before commit.",proof:{source:"file",path:"store",line:1,quote:"write(row)"}}]}' > "$w/baseline"
update() { jq "$1" "$w/baseline" > "$w/final.json"; }
check() { ruby "$checker" check "$w" review-1 "$head"; }
published() {
  ruby -r "$checker" -rjson -e '
    w, head = ARGV
    read = ->(f) { JSON.parse(File.read(File.join(w,f))) }
    receipts = %w[correctness tests].map { |lane| read.call("findings/#{lane}.json") }
    puts JSON.generate(WitnessDecisions.verify(read.call("final.json"), "review-1", head, receipts,
      read.call("discussions.json"), inputs_dir: File.join(w,"inputs")))
  ' "$w" "$head"
}
update '.'
t_status 'independent evidence is accepted' 0 check
t_eq 'same underlying issue yields a single high-confidence finding' '1 high' "$(published | jq -r '"\(length) \(.[0].confidence)"')"
update 'del(.groups[0].impact)'
t_status 'a confirmed finding requires concrete impact' 1 check
update '.groups[0].confidence="medium"'
t_eq 'moderate confidence stays private even when both specialists agree' '[]' "$(published)"
update '.groups[0].severity="low"'
t_eq 'low impact stays private' '[]' "$(published)"
update '.groups[0]={sources:["correctness:1","tests:1"],decision:"already_discussed",discussion_id:"existing-1",reason:"The author reported this in the existing discussion."}'
t_eq 'existing discussion stays private' '[]' "$(published)"
update '.groups[0]={sources:["correctness:1","tests:1"],decision:"already_discussed",discussion_id:"absent",reason:"Already reported."}'
t_status 'cannot cite an invented discussion' 1 check
update '.groups[0].sources=["correctness:1"]'
t_status 'cannot silently discard a candidate' 1 check
update '.groups[0].sources+=["correctness:1"]'
t_status 'cannot use a candidate twice' 1 check
update '.groups[0].proof.quote="invented evidence"'
t_status 'false source citation' 1 check
update '.groups[0].proof.path="../store"'
t_status 'citation outside the checkout' 1 check
update '.groups[0].proof.path="other"'
t_status 'proof must match the claimed path' 1 check
update '.groups[0].proof={source:"file",path:"store",line:2,quote:"commit()"}'
t_status 'proof must match the claimed source line' 1 check
update '.groups[0].proof={source:"diff",line:6,quote:"+write(row)"}'
t_status 'addition verified against its exact publication position' 0 check
update '.groups[0].proof={source:"diff",line:5,quote:"-guard(row)"}'
t_status 'deletion cannot prove a new-side anchor' 1 check
update '.groups[0].proof={source:"diff",line:7,quote:" commit()"}'
t_status 'unchanged diff lines cannot prove a finding' 1 check
update '.groups[0].proof={source:"diff",line:3,quote:"+++ b/store"}'
t_status 'diff headers cannot prove a finding' 1 check
anchor_side() {
  for lane in correctness tests; do
    jq --arg side "$1" '.findings[0].side=$side' "$w/findings/$lane.json" > "$w/findings/$lane.changed"
    mv -f "$w/findings/$lane.changed" "$w/findings/$lane.json"
  done
  digest="$(ruby "$checker" inputs "$w" | jq -er .input_digest)" || exit 1
  jq --arg digest "$digest" '.input_digest=$digest' "$w/baseline" > "$w/baseline.changed"
  mv -f "$w/baseline.changed" "$w/baseline"
}
anchor_side old
update '.groups[0].proof={source:"diff",line:5,quote:"-guard(row)"}'
t_status 'deletion verified against a matching old-side anchor' 0 check
t_eq 'old-side publication coordinates are retained' 'store/1/old' "$(published | jq -r '.[0] | "\(.file)/\(.line)/\(.side)"')"
update '.groups[0].proof={source:"file",path:"store",line:1,quote:"write(row)"}'
t_status 'new source cannot prove an old-side anchor' 1 check
anchor_side new
update '.'
printf '%s\n' 'local modification' > "$w/inputs/checkout/store"
t_status 'proof is read from the commit object' 0 check
# A review after an earlier one decides each of that review's findings.
git -C "$w/inputs/checkout" checkout -q -- store
mkdir -p "$w/inputs/previous"
printf '%s\n' 'diff --git a/store b/store' '--- a/store' '+++ b/store' '@@ -1,2 +1,2 @@' '-insert(row)' '+write(row)' ' commit()' > "$w/inputs/previous/changes.patch"
echo '[{"file":"store","line":9,"side":"new","severity":"high","confidence":"high","claim":"The insert has no guard."}]' > "$w/inputs/previous/findings.json"
t_eq 'an earlier finding is a candidate' 'The insert has no guard.' "$(ruby "$checker" inputs "$w" | jq -r '.candidates["earlier:1"].claim')"
update '.'
t_status 'inputs without the earlier finding are refused' 1 check
digest="$(ruby "$checker" inputs "$w" | jq -er .input_digest)" || exit 1
jq --arg digest "$digest" '.input_digest=$digest' "$w/baseline" > "$w/baseline.changed" && mv -f "$w/baseline.changed" "$w/baseline"
fixed='{sources:["earlier:1"],decision:"fixed",reason:"The insert is gone.",proof:{source:"changes",line:5,quote:"-insert(row)"}}'
update '.'
t_status 'an earlier finding cannot be left out' 1 check
t_contains 'the check names it' 'earlier:1' "$T_OUT"
update ".groups+=[$fixed]"
t_status 'a fix is proved by a line that changed since' 0 check
t_eq 'a fixed finding is not published' 1 "$(published | jq length)"
follow() { ruby -r "$checker" -rjson -e 'puts JSON.generate(WitnessDecisions.follow(JSON.parse(File.read(ARGV[0]))))' "$w/final.json"; }
t_eq 'the gate learns what is new and what is fixed' '{"continues":[[]],"fixed":[0]}' "$(follow)"
update '.groups[0].sources+=["earlier:1"]'
t_eq 'and which finding continues an earlier one' '{"continues":[[0]],"fixed":[]}' "$(follow)"
update '.groups[0].sources+=["earlier:1"]|.groups[0].confidence="medium"'
t_eq 'counting published ones only' '{"continues":[],"fixed":[]}' "$(follow)"
update ".groups+=[$fixed|del(.proof)]"
t_status 'a fix needs a proof' 1 check
update ".groups+=[$fixed|.proof.line=7|.proof.quote=\" commit()\"]"
t_status 'an unchanged line proves no fix' 1 check
update ".groups+=[$fixed|.proof.quote=\"-delete(row)\"]"
t_status 'neither does an invented one' 1 check
update ".groups+=[$fixed|.proof={source:\"diff\",line:6,quote:\"+write(row)\"}]"
t_status 'nor a line of the whole diff' 1 check
update ".groups=[.groups[0]|.sources=[\"correctness:1\"]]+[$fixed|.sources=[\"tests:1\",\"earlier:1\"]]"
t_status 'a new finding cannot be declared fixed' 1 check
update '.groups=[(.groups[0]|.sources=["correctness:1","tests:1"]|{sources,decision:"dismissed",reason:"The caller serializes writes."}),(.groups[0]|.sources=["earlier:1"]|.claim="The row can still repeat.")]'
t_status 'an earlier finding that remains is confirmed again' 0 check
t_eq 'at its current line, not the earlier one' 'store/1/The row can still repeat.' "$(published | jq -r '.[0]|"\(.file)/\(.line)/\(.claim)"')"
printf '%s' '' > "$w/inputs/previous/changes.patch"
update ".groups+=[$fixed]"
t_status 'nothing is fixed when nothing changed' 1 check
rm -rf "$w/inputs/previous"
update '.'
echo '[]' > "$w/discussions.json"
t_status 'stale snapshot requires new assessment' 1 check
t_done
