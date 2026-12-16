# Every check of an automation leaves its last result where order list, order
# show and the control center read it: scheduled and Run now, of both kinds,
# including one that started nothing, failed or was killed.
. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"
records="$city/.gc/bulletfarm/sweeps"
mkdir -p "$city/.gc/bulletfarm" "$city/orders" "$T_SCRATCH/bin" "$T_SCRATCH/forge" "$T_SCRATCH/forge-fixture"
cp -f "$T_ROOT/tests/fixtures/forge/qa/routes" "$T_SCRATCH/forge-fixture/routes"
: > "$city/city.toml"
printf '%s\n' '[[rig]]' 'name = "demo"' 'path = "/example/rig"' > "$city/.gc/site.toml"
# The forge CLI replays a listing, refuses with a message that quotes
# credentials, or waits so a check can be caught in the middle.
cat > "$T_SCRATCH/bin/gh" <<'GH'
#!/bin/bash
if [ -f "$BF_TEST_DIR/forge-fails" ]; then /bin/cat "$BF_TEST_DIR/forge-fails" >&2; exit 1; fi
if [ -f "$BF_TEST_DIR/forge-waits" ]; then echo "$$" > "$BF_TEST_DIR/forge-pid"; mv -f "$BF_TEST_DIR/forge-pid" "$BF_TEST_DIR/forge-waiting"; exec sleep 30; fi
exec "$BF_TEST_DIR/real/gh" "$@"
GH
# The fixture CLI answers as the program it is called as.
mkdir -p "$T_SCRATCH/real"
ln -s "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "$T_SCRATCH/real/gh"
chmod +x "$T_SCRATCH/bin/gh"
export BF_TEST_DIR="$T_SCRATCH" PATH="$T_SCRATCH/bin:$PATH" GC_BIN="$T_ROOT/tests/fixtures/qa-sweep/gc.rb"
export BF_FAKE_DIR="$T_SCRATCH/forge-fixture" BF_FAKE_STATE="$T_SCRATCH/forge" BF_FAKE_SCENARIO=""
export BF_QA_SWEEP_STATE="$T_SCRATCH/rig.json" BF_SWEEP_STATE="$T_SCRATCH/beads"
unset ORDER_DIR
head=1111111111111111111111111111111111111111
jq -n --arg h "$head" '{features:[{id:"demo-source",status:"closed",metadata:{"bf.phase":"draft","bf.flow":"direct","bf.rig":"demo","bf.pr_number":"7","bf.published_head":$h,"bf.forge":"github","bf.forge_host":"github.com","bf.forge_repo":"example-org/widgets"}}],runs:[]}' > "$BF_QA_SWEEP_STATE"
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" "$@"; }
qa() { bf qa-sweep qa-demo; }
# As gc runs it: ORDER_DIR names the directory that holds the order.
scheduled() { ORDER_DIR="$city/orders" bf qa-sweep qa-demo; }
last() { bf qa-order list --json | jq -r ".orders[0].lastCheck | $1"; }
listing() { # NUMBER DRAFT
  local body
  body="$(jq -nc --argjson number "$1" --argjson draft "$2" --arg head "$head" \
    '{data:{repository:{pullRequests:{pageInfo:{hasNextPage:false,endCursor:null},nodes:[{number:$number,title:"Fixture change",url:("https://github.com/example-org/widgets/pull/"+($number|tostring)),isDraft:$draft,additions:1,deletions:0,updatedAt:"2026-12-05T10:00:00Z",headRefName:"feature/fixture",baseRefName:"main",headRefOid:$head,author:{login:"alice-dev"},labels:{nodes:[]}}]}}}}')"
  printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n%s\n' "$body" > "$BF_FAKE_DIR/list.http"
}

bf qa-order create qa-demo --forge github --repository example-org/widgets || exit 1
t_eq 'a new automation has no check' null "$(last .)"
t_contains 'the text list says so' 'no check recorded' "$(bf qa-order list)"
t_status 'a disabled automation does not check' 0 qa
t_eq 'so nothing is recorded' null "$(last .)"
bf qa-order enable qa-demo || exit 1

# --- what a finished check records ---
listing 7 true
t_status 'a scheduled check that starts nothing' 0 scheduled
t_eq 'is recorded with its reason' 'interval/nothing/0/No draft became ready for review since the last check.' \
  "$(last '"\(.trigger)/\(.result)/\(.startedRuns)/\(.message)"')"
t_status 'its times are ISO 8601 and in order' 0 jq -en --argjson c "$(last .)" \
  '($c.startedAt | test("^[0-9-]{10}T[0-9:]{8}\\.[0-9]{3}Z$")) and $c.startedAt <= $c.finishedAt'
t_contains 'the text list shows it' ': nothing to start. No draft became ready' "$(bf qa-order list)"
t_status 'a dry run is not a check' 0 bf qa-order verify qa-demo
t_eq 'the scheduled check is still the last one' interval "$(last .trigger)"
listing 7 false
t_status 'Run now starts a run' 0 bf qa-sweep qa-demo --json
t_eq 'Run now is recorded as such' 'run_now/started/1/Started 1 AI Manual QA run.' \
  "$(last '"\(.trigger)/\(.result)/\(.startedRuns)/\(.message)"')"
t_status 'show prints one automation' 0 bf qa-order show qa-demo
t_contains 'with its settings' 'repository: example-org/widgets' "$T_OUT"
t_contains 'and its last check' ' (Run now): started 1 run' "$T_OUT"
t_eq 'show --json is the list entry' "$(bf qa-order list --json | jq -cS '.orders[0]')" "$(bf qa-order show qa-demo --json | jq -cS .)"
t_status 'show of an unknown automation' 1 bf qa-order show qa-none
t_status 'show needs a name' 2 bf qa-order show

# --- a failed check names its reason without credentials ---
printf 'GH_TOKEN=plain-value-from-the-env-file\n' > "$city/.gc/bulletfarm/forge.env"
chmod 600 "$city/.gc/bulletfarm/forge.env"
export GITLAB_TOKEN=plain-value-from-the-environment
printf 'HTTP 401: Bad \033[31mcredentials\033[0m %s\n' \
  'ghp_abcdefghijklmnopqrstuvwxyz012345 glpat-abcdefgh12345678 https://bot:hunter2secret@example.test/x Authorization: Bearer abc.def.ghi-jkl plain-value-from-the-env-file plain-value-from-the-environment ?private_token=qwertyuiop' > "$T_SCRATCH/forge-fails"
t_status 'a forge failure fails the check' 1 qa
message="$(last .message)"
t_eq 'the failure is recorded' 'failed/0' "$(last '"\(.result)/\(.startedRuns)"')"
t_contains 'with the forge CLI reason' 'HTTP 401: Bad credentials [hidden] ' "$message"
t_not_contains 'and not the script that reported it' 'forge.sh exited' "$message"
for secret in ghp_ glpat-abc hunter2 abc.def plain-value qwertyuiop; do
  t_not_contains "no credential in the record: $secret" "$secret" "$message$(cat "$records/qa-demo.json")"
done
head -c 5000 /dev/zero | tr '\0' 'x' > "$T_SCRATCH/forge-fails"
qa >/dev/null 2>&1
t_status 'a long reason is cut short' 0 test "$(last '.message | length')" -le 400
rm -f "$T_SCRATCH/forge-fails" "$city/.gc/bulletfarm/forge.env"
unset GITLAB_TOKEN

# --- two checks at once, and one killed midway ---
: > "$T_SCRATCH/forge-waits"
ruby --disable-gems "$T_ROOT/commands/qa-sweep/sweep.rb" "$city" "$city/orders" qa-demo "$(printf 'demo\t/example/rig')" 0 >/dev/null 2>&1 &
sweep_pid=$!
tries=0
until [ -f "$T_SCRATCH/forge-waiting" ] || [ "$tries" -ge 100 ]; do sleep 0.1; tries=$((tries + 1)); done
t_eq 'a check in progress is shown as running' 'running/null' "$(last '"\(.result)/\(.finishedAt)"')"
started="$(last .startedAt)"
t_status 'a second check steps aside' 0 scheduled
t_contains 'and says why' 'already sweeping' "$T_OUT"
t_eq 'without replacing the record of the first' "running/$started" "$(last '"\(.result)/\(.startedAt)"')"
kill -9 "$sweep_pid"; wait "$sweep_pid" 2>/dev/null
kill "$(cat "$T_SCRATCH/forge-waiting")" 2>/dev/null
t_eq 'a killed check is shown as interrupted' "interrupted/$started/null" "$(last '"\(.result)/\(.startedAt)/\(.finishedAt)"')"
t_contains 'in words' 'did not finish' "$(bf qa-order list)"
rm -f "$T_SCRATCH/forge-waits"
t_status 'the next check runs' 0 scheduled
t_eq 'and replaces the record' nothing "$(last .result)"

# --- a record nobody can read ---
for bad in '' '{' '[]' '{"version":2}' '{"version":1,"watch":"github/github.com/example-org/widgets","trigger":"interval","startedAt":"yesterday","startedRuns":0}' \
  '{"version":1,"watch":"github/github.com/example-org/widgets","trigger":"interval","startedAt":"2026-12-01T00:00:00Z","finishedAt":"2026-12-01T00:00:01Z","startedRuns":"x","result":"nothing","message":""}' \
  '{"version":1,"watch":"github/github.com/example-org/widgets","trigger":"interval","startedAt":"2026-12-01T00:00:00Z","finishedAt":"2026-12-01T00:00:01Z","startedRuns":0,"result":"surprise","message":""}'; do
  printf '%s' "$bad" > "$records/qa-demo.json"
  t_status "the list survives a malformed record: $bad" 0 bf qa-order list --json
  t_eq 'and shows no check' null "$(jq -r '.orders[0].lastCheck' <<< "$T_OUT")"
done
head -c 20000 /dev/zero | tr '\0' ' ' > "$records/qa-demo.json"
t_eq 'an oversized record is ignored' null "$(last .)"
printf '{' > "$records/qa-demo.json"
t_status 'the next check replaces a malformed record' 0 scheduled
t_eq 'with a readable one' nothing "$(last .result)"
rm -rf "$records"; : > "$records"
t_status 'a record that cannot be written does not stop the check' 0 scheduled
t_contains 'and the check says so' 'sweep record:' "$T_OUT"
rm -f "$records"
for n in 1 2 3; do scheduled >/dev/null || exit 1; done
t_eq 'checks leave one record, not a log' '.gitkeep-free: qa-demo.json qa-demo.lock' ".gitkeep-free: $(ls -A "$records" | tr '\n' ' ' | sed 's/ $//')"

# --- edited, removed and renamed orders ---
bf qa-order edit qa-demo --settings '{"forge":"github","repository":"example-org/other","rig":"demo"}' || exit 1
t_eq 'a check of the previous repository is not this one' null "$(last .)"
bf qa-order edit qa-demo --settings '{"forge":"github","repository":"example-org/widgets","rig":"demo","interval":"9m"}' || exit 1
t_eq 'another edit keeps the last check' nothing "$(last .result)"
mv -f "$city/orders/qa-demo.toml" "$T_SCRATCH/qa-demo.toml"
sed 's/qa-demo/qa-renamed/' "$T_SCRATCH/qa-demo.toml" > "$city/orders/qa-renamed.toml"
t_eq 'an order renamed by hand starts without a check' null "$(last .)"
bf order create review-demo --forge github --repository example-org/widgets || exit 1
t_eq 'the next create drops the record left behind' '' "$(ls -A "$records")"
mv -f "$T_SCRATCH/qa-demo.toml" "$city/orders/qa-demo.toml"; rm -f "$city/orders/qa-renamed.toml"
scheduled >/dev/null || exit 1
bf qa-order remove qa-demo || exit 1
t_eq 'a removed automation leaves no record' '' "$(ls -A "$records")"

# --- Code Review ---
export GC_BIN="$T_ROOT/tests/fixtures/sweep/gc.rb" BF_FAKE_DIR="$T_ROOT/tests/fixtures/forge/github"
review() { rm -f "$BF_FAKE_STATE"/seq.*; bf review-sweep review-demo; }
checked() { bf order show review-demo --json | jq -r ".lastCheck | $1"; }
settings() { printf '{"forge":"github","repository":"example-org/widgets","filters":{"authors":["%s"]},"caps":{"max_parallel_reviews":1,"pause_after_failures":1}}' "$1"; }
bf order edit review-demo --settings "$(settings nobody)" || exit 1
bf order enable review-demo || exit 1
t_status 'a review check that starts nothing' 0 review
t_eq 'is recorded' 'run_now/nothing/No eligible changes to review.' "$(checked '"\(.trigger)/\(.result)/\(.message)"')"
before="$(checked .startedAt)"
t_status 'a preview' 0 bf review --dry-run --order review-demo
t_eq 'is not a check' "$before" "$(checked .startedAt)"
printf 'could not resolve host\n' > "$T_SCRATCH/forge-fails"
t_status 'a review check that cannot read the forge' 1 review
t_eq 'is recorded as failed' failed "$(checked .result)"
t_contains 'with the reason' 'could not resolve host' "$(checked .message)"
rm -f "$T_SCRATCH/forge-fails"
bf order edit review-demo --settings "$(settings alice-dev)" || exit 1
t_status 'a review check that starts a review' 0 review
t_eq 'is recorded' 'started/1/Started 1 review.' "$(checked '"\(.result)/\(.startedRuns)/\(.message)"')"
t_status 'a review check at the limit' 0 review
t_eq 'is recorded as limited' limited "$(checked .result)"
jq '.roots[0].status="closed" | .roots[0].metadata["gc.outcome"]="fail"' "$BF_SWEEP_STATE" > "$T_SCRATCH/fail"
mv -f "$T_SCRATCH/fail" "$BF_SWEEP_STATE"
t_status 'a review check that pauses the automation' 0 review
t_eq 'is recorded as paused' 'paused/The automation paused itself after 1 consecutive review failures.' "$(checked '"\(.result)/\(.message)"')"
bf order enable review-demo || exit 1
sed 's/^rig = .*/rig = "gone"/' "$city/orders/review-demo.toml" > "$T_SCRATCH/gone.toml"
cp -f "$T_SCRATCH/gone.toml" "$city/orders/review-demo.toml"
t_status 'a check whose rig is not bound' 2 review
t_contains 'names the setting to fix' 'no rig named gone' "$(checked .message)"
t_eq 'the paused banner poll reads no checks' '{"orders":[]}' "$(bf order list --paused-only --json)"
t_done
