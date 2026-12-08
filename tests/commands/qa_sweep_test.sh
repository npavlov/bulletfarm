# QA watches use strict atomic order writes, replay a local fake GitHub forge,
# and dispatch through a persistent rig double. No live forge is contacted.
. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"
mkdir -p "$city/.gc" "$city/orders" "$T_SCRATCH/bin" "$T_SCRATCH/forge" "$T_SCRATCH/forge-fixture"
cp -f "$T_ROOT/tests/fixtures/forge/qa/routes" "$T_SCRATCH/forge-fixture/routes"
: > "$city/city.toml"
printf '%s\n' '[[rig]]' 'name = "demo"' 'path = "/example/rig"' > "$city/.gc/site.toml"
ln -s "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "$T_SCRATCH/bin/gh"
chmod +x "$T_ROOT/tests/fixtures/qa-sweep/gc.rb"
export PATH="$T_SCRATCH/bin:$PATH" GC_BIN="$T_ROOT/tests/fixtures/qa-sweep/gc.rb"
export BF_FAKE_DIR="$T_SCRATCH/forge-fixture" BF_FAKE_STATE="$T_SCRATCH/forge" BF_FAKE_SCENARIO=""
export BF_QA_SWEEP_STATE="$T_SCRATCH/rig.json"
head1="1111111111111111111111111111111111111111"
head2="2222222222222222222222222222222222222222"
head3="3333333333333333333333333333333333333333"
jq -n --arg h1 "$head1" --arg h2 "$head2" --arg h3 "$head3" '{features:[
 {id:"demo-source",status:"closed",metadata:{"bf.phase":"draft","bf.flow":"direct","bf.rig":"demo","bf.pr_number":"7","bf.published_head":$h1,"bf.forge":"github","bf.forge_host":"github.com","bf.forge_repo":"example-org/widgets"}},
 {id:"demo-source-2",status:"closed",metadata:{"bf.phase":"draft","bf.flow":"direct","bf.rig":"demo","bf.pr_number":"7","bf.published_head":$h2,"bf.forge":"github","bf.forge_host":"github.com","bf.forge_repo":"example-org/widgets"}},
 {id:"demo-source-3",status:"closed",metadata:{"bf.phase":"draft","bf.flow":"direct","bf.rig":"demo","bf.pr_number":"9","bf.published_head":$h3,"bf.forge":"github","bf.forge_host":"github.com","bf.forge_repo":"example-org/widgets"}},
 {id:"demo-source-4",status:"closed",metadata:{"bf.phase":"draft","bf.flow":"direct","bf.rig":"demo","bf.pr_number":"10","bf.published_head":$h1,"bf.forge":"github","bf.forge_host":"github.com","bf.forge_repo":"example-org/widgets"}}
],runs:[]}' > "$BF_QA_SWEEP_STATE"
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" "$@"; }
sweep() { bf qa-sweep qa-demo; }
listing() {
  local number="$1" draft="$2" head="$3" body
  body="$(jq -nc --argjson number "$number" --argjson draft "$draft" --arg head "$head" \
    '{data:{repository:{pullRequests:{pageInfo:{hasNextPage:false,endCursor:null},nodes:[{number:$number,title:"Fixture change",url:("https://github.com/example-org/widgets/pull/"+($number|tostring)),isDraft:$draft,additions:1,deletions:0,updatedAt:"2026-12-05T10:00:00Z",headRefName:"feature/fixture",baseRefName:"main",headRefOid:$head,author:{login:"alice-dev"},labels:{nodes:[]}}]}}}}')"
  printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n%s\n' "$body" > "$BF_FAKE_DIR/list.http"
}
listing_pair() {
  local draft="$1" body
  body="$(jq -nc --argjson draft "$draft" --arg bad "$head3" --arg good "$head1" \
    '{data:{repository:{pullRequests:{pageInfo:{hasNextPage:false,endCursor:null},nodes:[
      {number:8,title:"Missing source",url:"https://github.com/example-org/widgets/pull/8",isDraft:$draft,additions:1,deletions:0,updatedAt:"2026-12-05T10:00:00Z",headRefName:"feature/missing",baseRefName:"main",headRefOid:$bad,author:{login:"alice-dev"},labels:{nodes:[]}},
      {number:10,title:"Viable source",url:"https://github.com/example-org/widgets/pull/10",isDraft:$draft,additions:1,deletions:0,updatedAt:"2026-12-05T10:00:00Z",headRefName:"feature/viable",baseRefName:"main",headRefOid:$good,author:{login:"alice-dev"},labels:{nodes:[]}}
    ]}}}}')"
  printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n%s\n' "$body" > "$BF_FAKE_DIR/list.http"
}

t_status 'create QA watch disabled with normalized defaults' 0 bf qa-order create qa-demo --forge github --repository example-org/widgets
t_eq 'new watch is disabled' 'false/github/github.com/example-org/widgets/5m' \
  "$(bf qa-order list --json | jq -r '.orders[0]|"\(.enabled)/\(.forge)/\(.host)/\(.repository)/\(.interval)"')"
t_status 'duplicate repository watch rejected before rename' 1 bf qa-order create qa-other --forge github --repository EXAMPLE-ORG/WIDGETS
t_status 'review watch may coexist for same repository' 0 bf order create review-demo --forge github --repository example-org/widgets
t_status 'QA edit preserves disabled state' 0 bf qa-order edit qa-demo --settings '{"forge":"github","repository":"example-org/widgets","rig":"demo","description":"Fixture QA","interval":"2m","timeout":"10m"}'
t_eq 'edited settings retained' 'false/2m/10m/demo' "$(bf qa-order list --json | jq -r '.orders[0]|"\(.enabled)/\(.interval)/\(.timeout)/\(.rig)"')"
t_status 'invalid QA settings rejected' 1 bf qa-order edit qa-demo --settings '{"forge":"github","repository":"not-a-repository"}'
t_contains 'validation names repository' '[qa] repository' "$T_OUT"
t_status 'enable QA watch' 0 bf qa-order enable qa-demo

listing 7 false "$head1"
t_status 'already ready on first observation is not a transition' 0 sweep
t_contains 'no first-observation dispatch' 'started 0' "$T_OUT"
t_eq 'no automatic run yet' 0 "$(jq '.runs|length' "$BF_QA_SWEEP_STATE")"
listing 7 true "$head1"
t_status 'observe draft revision' 0 sweep
listing 7 false "$head1"
t_status 'draft to ready dispatches pinned feature' 0 sweep
t_contains 'run returned' '#7 -> qa-run-1' "$T_OUT"
t_status 'run carries rule, change, source and revision' 0 jq -e --arg h "$head1" \
  '.runs[0].metadata as $m|$m["bf.qa_order"]=="qa-demo" and $m["bf.qa_change_number"]=="7" and $m["bf.qa_change_url"]=="https://github.com/example-org/widgets/pull/7" and $m["bf.qa_source"]=="demo-source" and $m["bf.qa_head"]==$h' "$BF_QA_SWEEP_STATE"
t_status 'trusted automation metadata reaches internal invocation' 0 jq -e \
  '.invocations[0].environment|."BF_QA_AUTOMATION"=="qa-demo" and ."BF_QA_CHANGE_NUMBER"=="7"' "$BF_QA_SWEEP_STATE"
t_status 'repeat ready delivery deduplicated' 0 sweep
t_contains 'same revision not repeated' 'started 0' "$T_OUT"
listing 7 true "$head1"
sweep >/dev/null || exit 1
listing 7 false "$head1"
t_status 'repeat draft-ready cycle for same revision deduplicated' 0 sweep
t_eq 'still one run for first revision' 1 "$(jq '.runs|length' "$BF_QA_SWEEP_STATE")"
listing 7 true "$head2"
sweep >/dev/null || exit 1
listing 7 false "$head2"
t_status 'new revision dispatches again after its own transition' 0 bf qa-sweep qa-demo --json
t_eq 'JSON names the started QA run' 'started/7/qa-run-2' \
  "$(printf '%s' "$T_OUT" | jq -r '"\(.status)/\(.runs[0].number)/\(.runs[0].runId)"')"
t_eq 'new revision creates second run' 2 "$(jq '.runs|length' "$BF_QA_SWEEP_STATE")"

listing 8 true "$head3"
sweep >/dev/null || exit 1
listing 8 false "$head3"
t_status 'missing source feature is explicit' 1 sweep
t_contains 'missing prerequisite names source feature' 'no finished source feature matches' "$T_OUT"
export BF_QA_DISPATCH_FAIL=1
listing 9 true "$head3"
sweep >/dev/null || exit 1
listing 9 false "$head3"
t_status 'failed dispatch is reported' 1 sweep
unset BF_QA_DISPATCH_FAIL
t_status 'failed dispatch remains retryable next sweep' 0 sweep
t_contains 'retry starts run' '#9 -> qa-run-3' "$T_OUT"

listing_pair true
sweep >/dev/null || exit 1
listing_pair false
t_status 'one failing change does not starve a later viable change' 1 sweep
t_contains 'failure remains visible' 'QA #8: no finished source feature matches' "$T_OUT"
t_contains 'later viable change dispatched' '#10 -> qa-run-4' "$T_OUT"
t_eq 'exactly one later run created' 4 "$(jq '.runs|length' "$BF_QA_SWEEP_STATE")"

t_status 'disable watch' 0 bf qa-order disable qa-demo
: > "$BF_FAKE_STATE/calls"
t_status 'disabled watch succeeds without scheduling work' 0 sweep
t_contains 'disabled result' 'disabled' "$T_OUT"
t_status 'a disabled automation answers JSON' 0 bf qa-sweep qa-demo --json
t_eq 'JSON says it is disabled' 'disabled/The automation is disabled.' "$(printf '%s' "$T_OUT" | jq -r '"\(.status)/\(.message)"')"
t_eq 'disabled watch never contacts forge' 0 "$(wc -l < "$BF_FAKE_STATE/calls" | tr -d ' ')"
t_status 'remove watch' 0 bf qa-order remove qa-demo
t_eq 'removed from shared list' 0 "$(bf qa-order list --json | jq '.orders|length')"
t_done
