# Contract: every publication onto an existing draft PR/MR refreshes the
# Verification section of its description, and only that section, through the
# one forge interface on GitHub and GitLab. What a person wrote survives byte
# for byte. A forge that fails while the description is read or written leaves
# it as it was and the gate tries again (exit 75); a change that is ready
# stays ready; one that merged is not rewritten. The section says for each
# acceptance criterion what verified it, and a receipt whose mapping names a
# command that did not pass is refused. Paths of this machine are not published
# (lib/local-paths.rb); the run's own record and a person's text keep theirs. gc is the fixture fake, the forges the
# recorded fakes, the remote a local bare repository.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
rig="$S/rig"; city="$S/city"; base="$S/trees"; remote="$S/remote.git"; run=demo-run
export GIT_CONFIG_GLOBAL="$S/global.gitconfig" GIT_CONFIG_NOSYSTEM=1
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST BULLETFARM_RIG BULLETFARM_RIG_DIR \
  BULLETFARM_WORKTREE_BASE GC_RIG GC_RIG_ROOT BF_FAKE_SCENARIO
export GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc" BF_FIXTURE_DB="$S/beads.json" GC_BEAD_ID=demo-solo
export BF_FORGE_RETRIES=0 BF_FORGE_SLEEP=true
mkdir -p "$S/bin"
for cli in gh glab; do
  cat > "$S/bin/$cli" <<STUB
#!/bin/bash
export BF_FAKE_DIR="$S/responses" BF_FAKE_STATE="$S/forge"
exec "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "\$@"
STUB
  chmod +x "$S/bin/$cli"
done
export PATH="$S/bin:$PATH"

git init -q --bare "$remote" && git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name Fixture && git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/demo" "$rig/.bulletfarm" "$city/.gc/bulletfarm/profiles/demo" "$S/receipts"
echo 'A feature' > "$rig/specs/demo/source.md"
cat > "$rig/.bulletfarm/profile.toml" <<EOF2
schema = 1
languages = []
[surfaces]
source = ["src/**"]
[commands]
test = "test -f src/value.txt"
[final_checks.database]
command = "test -f src/value.txt && test -d '$city/.gc' && test -d $HOME"
verifies = "Constraints"
[final_checks.contract]
command = "true"
requires = ["false"]
advisory = true
EOF2
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
git -C "$rig" add . && git -C "$rig" commit -qm Seed || exit 1
git -C "$rig" remote add origin "$remote" && git -C "$rig" push -q origin main || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
tree="$(/bin/bash -c '. "$1/lib/worktree.sh"; bf_worktree_run "$2" "$3" "$4" main "$5"' _ "$T_ROOT" "$rig" "$base" "$run" "$start")" || exit 1
mkdir -p "$tree/src" && echo 'value' > "$tree/src/value.txt"
git -C "$tree" add . && git -C "$tree" commit -qm Implement || exit 1
head="$(git -C "$tree" rev-parse HEAD)"
receipt="$S/receipts/demo-solo.json"
good_receipt() {
  jq -n --arg tree "$tree" --arg head "$head" '{bead_id: "demo-solo", worktree: $tree, branch: "bulletfarm/run-demo-run", commits: [{sha: $head}],
    summary: "Implemented.", commands: [{name: "test", command: "test -f src/value.txt", exit_code: 0}], acceptance: [
      {criterion: "Value exists", met: true, evidence: "TestValue", commands: ["test"], test_ids: ["TestValue"]},
      {criterion: "Values are unique", met: true, evidence: "The constraint", commands: ["final_checks.database"]},
      {criterion: "The API is stable", met: true, evidence: "The schema", commands: ["test", "final_checks.contract"]},
      {criterion: "Written before the mapping", met: true, evidence: "src/value.txt"}]}' > "$receipt"
}

meta() { jq -r --arg k "$1" '."demo-run".metadata[$k] // empty' "$BF_FIXTURE_DB"; }
gate() { ruby --disable-gems "$T_ROOT/lib/pipeline-final.rb" "$city" demo "$rig" "$base" "$run" solo "$receipt"; }
pushed() { git -C "$remote" rev-parse -q --verify "refs/heads/bulletfarm/run-$run" >/dev/null && echo yes || echo no; }
# The fake replaces the description with one request; its body is the evidence.
writes() { awk -v m="$WRITE" -v e="$CHANGE" '$2 == m && $3 == e { print $1 }' "$S/forge/calls" 2>/dev/null; }
sent() { jq -j ".$TEXT" "$S/forge/body.$(writes | tail -n 1).json" > "$1"; }

# change NAME STATE DRAFT BODY_FILE — the forge's answer for the change.
change() {
  local state="$2" merged=null
  if [ "$FORGE" = github ]; then
    [ "$state" != merged ] || { state=closed; merged='"2026-11-30T11:00:00Z"'; }
    { printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n'
      jq -nc --arg s "$state" --argjson m "$merged" --argjson d "$3" --arg sha "$start" --rawfile b "$4" '{number: 7, title: "Demo", state: $s, merged_at: $m, draft: $d, body: $b,
        head: {ref: "bulletfarm/run-demo-run", sha: $sha}, base: {ref: "main"}, html_url: "https://github.com/example-org/widgets/pull/7"}'
    } > "$S/responses/$1.http"
  else
    [ "$state" != open ] || state=opened
    { printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n'
      jq -nc --arg s "$state" --argjson d "$3" --arg sha "$start" --rawfile b "$4" '{iid: 7, title: "Demo", state: $s, draft: $d, description: $b,
        source_branch: "bulletfarm/run-demo-run", target_branch: "main", sha: $sha, web_url: "https://gitlab.com/example-group/tools/widgets/-/merge_requests/7"}'
    } > "$S/responses/$1.http"
  fi
}
# answer RESPONSES WRITE_RESPONSES — what reading and writing the change returns, in order.
answer() {
  cp -f "$S/routes" "$S/responses/routes"
  printf 'GET %s %s\n%s %s %s\n' "$CHANGE" "$1" "$WRITE" "$CHANGE" "$2" >> "$S/responses/routes"
}
# The run being reworked: published at $start as change 7.
rework_run() {
  jq -n --arg start "$start" --arg url "$URL" '{
    "demo-run": {id: "demo-run", title: "Feature: demo", status: "open", issue_type: "convoy", metadata: {
      "bf.flow": "direct", "bf.rig": "demo", "bf.mode": "manual", "bf.phase": "implementing", "bf.spec_dir": "specs/demo",
      "bf.target": "main", "bf.start_commit": $start, "bf.implementation_base": $start, "bf.tester": "false", "bf.build_workflow": "demo-flow",
      "bf.rework_generation": "1", "bf.rework_base": $start, "bf.pr_number": "7", "bf.pr_url": $url}},
    "demo-solo": {id: "demo-solo", status: "closed", metadata: {"bf.run_id": "demo-run", "bf.role": "solo", "gc.attempt": "1", "gc.root_bead_id": "demo-flow"}}}' > "$BF_FIXTURE_DB"
  git --git-dir "$remote" update-ref -d "refs/heads/bulletfarm/run-$run" 2>/dev/null
  rm -rf "$S/forge" "$city/.gc/bulletfarm/check-results"; mkdir -p "$S/forge" # each case is a run of its own
}

# What a person made of the first attempt's description, with the section the
# gate wrote before the markers existed in the middle of it.
printf 'Rewritten by a person.  \r\n\n\n' > "$S/before"
printf '\n## Verification on staging\n\n- kept \t`as is`, é\n\n<!-- note to self -->\nmy notes: %s/notes, no newline at the end' "$city" > "$S/after"
cat > "$S/section" <<'OLD'
## Verification

The final gate ran these commands on 111111111111 before opening this draft:

- Failed: `final_checks.database` — Constraints (`test -f src/value.txt`) (advisory; exit 1)

Left to Manual QA: these final checks did not pass on this revision.

- `final_checks.database` — Constraints
OLD
cat "$S/before" "$S/section" "$S/after" > "$S/description"
before_bytes="$(wc -c < "$S/before" | tr -d ' ')"; after_bytes="$(wc -c < "$S/after" | tr -d ' ')"

suite() {
  FORGE="$1"; F="[$FORGE]"
  rm -rf "$S/responses"; cp -Rf "$T_ROOT/tests/fixtures/forge/$FORGE" "$S/responses"
  git config --file "$city/.gc/bulletfarm.conf" rig.demo.forge "$FORGE"
  if [ "$FORGE" = github ]; then
    WRITE=PATCH; TEXT=body; CHANGE=repos/example-org/widgets/pulls/7; URL=https://github.com/example-org/widgets/pull/7
    git config --file "$city/.gc/bulletfarm.conf" rig.demo.repository example-org/widgets
    create="POST repos/example-org/widgets/pulls"; refused=pr-exists.http
    list='repos/example-org/widgets/pulls?state=open&head=example-org%3Abulletfarm%2Frun-demo-run'
  else
    WRITE=PUT; TEXT=description; CHANGE=projects/example-group%2Ftools%2Fwidgets/merge_requests/7
    URL=https://gitlab.com/example-group/tools/widgets/-/merge_requests/7
    git config --file "$city/.gc/bulletfarm.conf" rig.demo.repository example-group/tools/widgets
    create="POST projects/example-group%2Ftools%2Fwidgets/merge_requests"; refused=mr-exists.http
    list='projects/example-group%2Ftools%2Fwidgets/merge_requests?state=opened&source_branch=bulletfarm%2Frun-demo-run'
  fi
  # The recorded routes without those this test plays itself.
  awk -v c="$CHANGE" '!($2 == c || $3 == c)' "$S/responses/routes" > "$S/routes"
  change draft open true "$S/description"
  change ready open false "$S/description"
  change merged merged false "$S/description"
  good_receipt

  # A rework refreshes the section in place and nothing else.
  rework_run; answer draft.http draft.http
  t_status "$F rework publishes onto the draft" 0 gate
  t_eq "$F one write to the description" 1 "$(writes | wc -l | tr -d ' ')"
  t_eq "$F nothing else is written" "[\"$TEXT\"]" "$(jq -c keys "$S/forge/body.$(writes).json")"
  sent "$S/sent"
  head -c "$before_bytes" "$S/sent" > "$S/sent-before"; tail -c "$after_bytes" "$S/sent" > "$S/sent-after"
  t_status "$F the text before the section is untouched" 0 cmp "$S/before" "$S/sent-before"
  t_status "$F the text after it is untouched" 0 cmp "$S/after" "$S/sent-after"
  body="$(cat "$S/sent")"
  t_contains "$F the section names the new revision" "ran these commands on ${head:0:12}" "$body"
  t_not_contains "$F the first attempt's results are gone" 111111111111 "$body"
  t_contains "$F a criterion verified by a command and its test" '- Verified: Value exists — by `test`: `TestValue` (Solo)' "$body"
  t_contains "$F one verified by a final check" '- Verified: Values are unique — by `final_checks.database` (Solo)' "$body"
  t_contains "$F one whose final check was skipped" '- Left to Manual QA: The API is stable — final_checks.contract was skipped: prerequisite' "$body"
  t_contains "$F one no receipt maps" '- Not recorded: Written before the mapping' "$body"
  t_contains "$F local paths are placeholders" "(\`test -f src/value.txt && test -d '{city}/.gc' && test -d ~\`)" "$body"
  t_contains "$F the run records the real command" "test -d '$city/.gc' && test -d $HOME" "$(meta bf.verification)"
  t_eq "$F the run records the same" 'verified,verified,manual_qa,not_recorded' "$(meta bf.verification | jq -r '[.criteria[].state] | join(",")')"
  t_eq "$F the run is published" draft "$(meta bf.phase)"

  # A ready change is refreshed and not turned back into a draft.
  rework_run; answer ready.http ready.http
  t_status "$F rework publishes onto a ready change" 0 gate
  t_eq "$F only its description is sent" "[\"$TEXT\"]" "$(jq -c keys "$S/forge/body.$(writes).json")"

  # The forge fails while the description is read: nothing written, retried.
  rework_run; answer 'draft.http bad-gateway.http draft.http' draft.http
  t_status "$F a failed read is temporary" 75 gate
  t_eq "$F nothing was written" '' "$(writes)"
  t_eq "$F the run is not published yet" implementing "$(meta bf.phase)"
  t_eq "$F no hard failure" '' "$(jq -r '."demo-solo".metadata["gc.failure_class"] // empty' "$BF_FIXTURE_DB")"
  t_status "$F the next try publishes" 0 gate
  t_eq "$F with one write" 1 "$(writes | wc -l | tr -d ' ')"
  # An answer without the description is not an empty description.
  jq -Rr 'if startswith("{") then (fromjson | del(.body, .description) | tojson) else . end' "$S/responses/draft.http" > "$S/responses/partial.http"
  rework_run; answer 'draft.http partial.http' draft.http
  t_status "$F a response without a description is temporary" 75 gate
  t_eq "$F and writes nothing" '' "$(writes)"
  # It fails while the description is written: retried with the whole text.
  rework_run; answer draft.http 'bad-gateway.http draft.http'
  t_status "$F a failed write is temporary" 75 gate
  t_status "$F the next try writes it" 0 gate
  sent "$S/again"
  # The failed try ran the check on the same files, and the text says so.
  t_contains "$F naming the gate that ran the check" '(not run again: it passed on the same files at ' "$(cat "$S/again")"
  sed 's/ (not run again: [^)]*)$//' "$S/again" > "$S/again-plain"
  t_status "$F the whole description again" 0 cmp "$S/sent" "$S/again-plain"

  # Merged: before the push the gate refuses it; after the push it keeps the
  # verification it was merged with.
  rework_run; answer merged.http merged.http
  t_status "$F a merged change takes no rework" 1 gate
  t_eq "$F nothing pushed or written" no/ "$(pushed)/$(writes)"
  rework_run; answer 'draft.http merged.http' merged.http
  t_status "$F merged while the gate pushed" 0 gate
  t_contains "$F says it left the description" 'change 7 is merged; its description was left as it is' "$T_OUT"
  t_eq "$F and did" '' "$(writes)"

  # A first publication that finds its draft open already (an attempt that
  # ended after opening it) refreshes it too.
  rework_run; answer draft.http draft.http
  jq '."demo-run".metadata |= del(.["bf.rework_generation"], .["bf.rework_base"], .["bf.pr_number"], .["bf.pr_url"])' "$BF_FIXTURE_DB" > "$S/db" && mv -f "$S/db" "$BF_FIXTURE_DB"
  awk -v c="${create#* }" '!($1 == "POST" && $2 == c)' "$S/responses/routes" > "$S/r" && mv -f "$S/r" "$S/responses/routes"
  { head -n 3 "$S/responses/draft.http"; tail -n 1 "$S/responses/draft.http" | jq -c '[.]'; } > "$S/responses/open-list.http"
  printf '%s %s\nGET %s open-list.http\n' "$create" "$refused" "$list" >> "$S/responses/routes"
  t_status "$F a draft that is already open" 0 gate
  sent "$S/again"
  t_status "$F is refreshed the same way" 0 cmp "$S/sent" "$S/again"

  # A mapping that names a command the receipt does not show passing.
  rework_run; answer draft.http draft.http
  jq '.acceptance[0].commands = ["integration"]' "$receipt" > "$S/r" && mv -f "$S/r" "$receipt"
  t_status "$F an unlisted command is refused" 1 gate
  t_contains "$F naming the criterion and the command" 'acceptance criterion "Value exists" names integration, which is not in this receipt'"'"'s commands' "$T_OUT"
  jq '.acceptance[0].commands = ["final_checks.absent"]' "$receipt" > "$S/r" && mv -f "$S/r" "$receipt"
  t_status "$F an undeclared final check is refused" 1 gate
  t_contains "$F naming it" 'names final_checks.absent, which the project profile does not declare' "$T_OUT"
  t_eq "$F nothing pushed or written for either" no/ "$(pushed)/$(writes)"
}
suite github
suite gitlab
t_done
