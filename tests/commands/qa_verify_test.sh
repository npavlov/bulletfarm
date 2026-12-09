# qa-order verify is a dry run of a QA automation against a local fake GitHub
# forge and a rig double: it says which open changes the next sweep would
# start QA on and why it skips the rest, and changes nothing anywhere.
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
jq -n --arg h1 "$head1" --arg h2 "$head2" '
  def feature($id; $pr; $head): {id:$id,status:"closed",metadata:{"bf.phase":"draft","bf.flow":"direct","bf.rig":"demo",
    "bf.pr_number":$pr,"bf.published_head":$head,"bf.forge":"github","bf.forge_host":"github.com","bf.forge_repo":"example-org/widgets"}};
  {features:[feature("demo-source";"7";$h1), feature("twin-a";"11";$h2), feature("twin-b";"11";$h2)],runs:[]}' > "$BF_QA_SWEEP_STATE"
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" "$@"; }
verify() { bf qa-order verify "$@" --json; }
observations="$city/.gc/bulletfarm/qa-orders/qa-demo.json"
# listing NUMBER:DRAFT:HEAD... — the open pull requests the fake forge returns.
listing() {
  local spec nodes='[]' number draft head
  for spec in "$@"; do
    number="${spec%%:*}"; draft="${spec#*:}"; draft="${draft%%:*}"; head="${spec##*:}"
    nodes="$(jq -c --argjson number "$number" --argjson draft "$draft" --arg head "$head" '. + [{number:$number,
      title:("Change "+($number|tostring)),url:("https://github.com/example-org/widgets/pull/"+($number|tostring)),
      isDraft:$draft,additions:1,deletions:0,updatedAt:"2026-12-05T10:00:00Z",headRefName:"feature/fixture",
      baseRefName:"main",headRefOid:$head,author:{login:"alice-dev"},labels:{nodes:[]}}]' <<< "$nodes")"
  done
  printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n%s\n' \
    "$(jq -nc --argjson nodes "$nodes" '{data:{repository:{pullRequests:{pageInfo:{hasNextPage:false,endCursor:null},nodes:$nodes}}}}')" \
    > "$BF_FAKE_DIR/list.http"
}
# verdict NUMBER — "decision/cause" for one change in the last JSON output.
verdict() { printf '%s' "$T_OUT" | jq -r --argjson n "$1" '.changes[]|select(.number==$n)|"\(.decision)/\(.cause)"'; }
# The rig double rewrites its file on every call, so compare its content.
fingerprint() { { cat "$observations" 2>/dev/null; jq -Sc . "$BF_QA_SWEEP_STATE"; ls "$city/orders"; } | cksum; }

t_status 'create QA watch' 0 bf qa-order create qa-demo --forge github --repository example-org/widgets
listing 7:false:"$head1" 8:true:"$head3"
before="$(fingerprint)"
: > "$BF_FAKE_STATE/calls"
t_status 'verify a disabled automation that has observed nothing' 0 verify qa-demo
t_eq 'assessed as if enabled, first check' 'false/true/demo/github.com/example-org/widgets' \
  "$(printf '%s' "$T_OUT" | jq -r '"\(.enabled)/\(.firstCheck)/\(.rig)/\(.host)/\(.repository)"')"
t_eq 'ready change never seen as a draft is skipped' 'skip/not_seen_as_draft' "$(verdict 7)"
t_eq 'draft is skipped' 'skip/draft' "$(verdict 8)"
t_contains 'message says nothing starts' 'Would start no AI Manual QA run for the 2 open pull requests.' "$T_OUT"
t_contains 'message names the disabled state' 'nothing starts until it is enabled' "$T_OUT"
t_eq 'only the read-only listing reached the forge' 'POST graphql' "$(awk '{print $2, $3}' "$BF_FAKE_STATE/calls" | sort -u)"
t_eq 'dry run recorded no observation, run or order' "$before" "$(fingerprint)"
t_status 'text output lists each verdict' 0 bf qa-order verify qa-demo
t_contains 'text names the skip' "$(printf 'skip\t#8\tChange 8\tStill a draft')" "$T_OUT"

t_status 'enable the watch' 0 bf qa-order enable qa-demo
listing 7:true:"$head1" 11:true:"$head2"
t_status 'sweep observes the drafts' 0 bf qa-sweep qa-demo
listing 7:false:"$head1" 11:false:"$head2" 12:false:"$head3"
before="$(fingerprint)"
t_status 'verify after drafts became ready' 0 verify qa-demo
t_eq 'observed draft now ready would start' 'start/ready_after_draft/demo-source' \
  "$(printf '%s' "$T_OUT" | jq -r '.changes[]|select(.number==7)|"\(.decision)/\(.cause)/\(.sourceRunId)"')"
t_eq 'two matching features are ambiguous' 'skip/ambiguous_source_feature' "$(verdict 11)"
t_eq 'unseen ready change skipped' 'skip/not_seen_as_draft' "$(verdict 12)"
t_eq 'not a first check once observed' 'false' "$(printf '%s' "$T_OUT" | jq -r '.firstCheck')"
t_contains 'message counts the starts' 'Would start AI Manual QA for 1 of the 3 open pull requests.' "$T_OUT"
t_eq 'dry run still changed nothing' "$before" "$(fingerprint)"
t_eq 'no QA run started by the dry run' 0 "$(jq '.runs|length' "$BF_QA_SWEEP_STATE")"

listing 7:false:"$head1"
t_status 'real sweep starts the run the dry run promised' 0 bf qa-sweep qa-demo
t_contains 'sweep started it' '#7 -> qa-run-1' "$T_OUT"
t_status 'verify after the sweep' 0 verify qa-demo
t_eq 'ready at the last check too' 'skip/no_transition' "$(verdict 7)"
listing 7:true:"$head1"
bf qa-sweep qa-demo >/dev/null || exit 1
listing 7:false:"$head1"
t_status 'verify a repeat transition at the same head' 0 verify qa-demo
t_eq 'already QA-d at this head' 'skip/already_started' "$(verdict 7)"
listing 7:true:"$head3"
bf qa-sweep qa-demo >/dev/null || exit 1
listing 7:false:"$head3"
t_status 'verify a new head without a published feature' 0 verify qa-demo
t_eq 'no finished feature at the head' 'skip/no_source_feature' "$(verdict 7)"

settings='{"forge":"github","repository":"example-org/widgets","rig":"demo"}'
before="$(fingerprint)"
t_status 'preview unsaved settings under the saved name' 0 verify qa-demo --settings "$settings"
t_eq 'same repository keeps the observations' 'false/true/skip/no_source_feature' \
  "$(printf '%s' "$T_OUT" | jq -r '"\(.firstCheck)/\(.enabled)/\(.changes[0].decision)/\(.changes[0].cause)"')"
t_status 'preview settings for another repository' 0 verify qa-demo --settings '{"forge":"github","repository":"example-org/gadgets"}'
t_eq 'another repository starts from no observations' 'true/example-org/gadgets/not_seen_as_draft' \
  "$(printf '%s' "$T_OUT" | jq -r '"\(.firstCheck)/\(.repository)/\(.changes[0].cause)"')"
t_status 'preview settings for a new automation' 0 verify qa-new --settings "$settings"
t_eq 'a new automation is disabled and has observed nothing' 'false/true/not_seen_as_draft' \
  "$(printf '%s' "$T_OUT" | jq -r '"\(.enabled)/\(.firstCheck)/\(.changes[0].cause)"')"
t_eq 'previews wrote no order file or observation' "$before" "$(fingerprint)"

t_status 'invalid settings name the field' 2 verify qa-new --settings '{"forge":"github","repository":"not-a-repository"}'
t_contains 'checker message' '[qa] repository' "$T_OUT"
t_not_contains 'staging path hidden' 'bf-qa-preview' "$T_OUT"
t_status 'settings must be JSON' 2 verify qa-new --settings '{'
t_status 'unbound rig is a setting to fix' 2 verify qa-new --settings '{"forge":"github","repository":"example-org/widgets","rig":"elsewhere"}'
t_contains 'rig named' 'no rig named elsewhere is bound' "$T_OUT"
t_status 'unknown automation' 2 verify qa-missing
t_contains 'unknown automation named' 'no QA automation named qa-missing' "$T_OUT"
t_status 'review names are refused' 2 verify review-demo
t_status 'stray arguments are refused' 2 verify qa-demo --force
printf 'HTTP/2.0 502 Bad Gateway\nContent-Type: application/json\n\n{"message":"Server Error"}\n' > "$BF_FAKE_DIR/list.http"
t_status 'a forge failure is exit 1' 1 verify qa-demo
t_contains 'forge failure reported by the verb' 'qa-order: ' "$T_OUT"
t_done
