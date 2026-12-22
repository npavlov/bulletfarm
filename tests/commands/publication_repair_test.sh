# Contract: a publication gate that is cut off after it pushed leaves a
# published run whose record is behind. It may stop before it closes the run,
# or before it records the new head. The next gate, resume, abort, rework and
# update recognise what was published, repair the record and publish nothing
# twice; a commit this run did not make is never taken for its own. gc is the
# fixture fake with one failing write, the forge the recorded GitHub fake,
# origin a bare repository.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
rig="$S/rig"; city="$S/city"; base="$S/trees"; remote="$S/remote.git"; run=demo-run; branch="bulletfarm/run-$run"
export GIT_CONFIG_GLOBAL="$S/global.gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name Fixture && git config --global user.email fixture@example.invalid
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST BULLETFARM_RIG BULLETFARM_RIG_DIR GC_RIG GC_RIG_ROOT GC_BEAD_ID
engine="$T_ROOT/tests/fixtures/pipeline/gc"
export GC_BIN="$engine" BF_FIXTURE_DB="$S/beads.json" BULLETFARM_WORKTREE_BASE="$base" BF_FORGE_RETRIES=0 BF_FORGE_SLEEP=true
mkdir -p "$S/bin" "$S/forge" "$S/responses" "$S/receipts"
cp -Rf "$T_ROOT/tests/fixtures/forge/github/." "$S/responses/"
cat > "$S/bin/gh" <<STUB
#!/bin/bash
export BF_FAKE_DIR="$S/responses" BF_FAKE_STATE="$S/forge"
exec "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "\$@"
STUB
# The store fails exactly where the gate is cut off.
cat > "$S/no-close" <<STUB
#!/bin/bash
[ "\$5 \$6 \$7" != "bd close $run" ] || { echo 'store: cut off' >&2; exit 1; }
exec "$engine" "\$@"
STUB
cat > "$S/no-record" <<STUB
#!/bin/bash
case "\$5 \$6 \$7 \$*" in "bd update $run "*bf.published_head=*) echo 'store: cut off' >&2; exit 1 ;; esac
exec "$engine" "\$@"
STUB
chmod +x "$S/bin/gh" "$S/no-close" "$S/no-record"
export PATH="$S/bin:$PATH"
found='GET repos/example-org/widgets/pulls?state=open&head=example-org%3Abulletfarm%2Frun-demo-run'
{ grep -v 'widgets/pulls/7 ' "$T_ROOT/tests/fixtures/forge/github/routes"
  printf 'GET repos/example-org/widgets/pulls/7 change-7.http\nPATCH repos/example-org/widgets/pulls/7 change-7.http\n%s list-10.http\n@away %s bad-gateway.http\n' \
    "$found" "$found"; } > "$S/responses/routes"

git init -q --bare "$remote" && git init -q -b main "$rig" || exit 1
mkdir -p "$rig/specs/demo" "$rig/.bulletfarm" "$city/.gc/bulletfarm/profiles/demo"
echo 'A feature' > "$rig/specs/demo/source.md"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["src/**"]\n[commands]\ntest="echo ran >> %s/checks"\n' "$S" > "$rig/.bulletfarm/profile.toml"
shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
git -C "$rig" add . && git -C "$rig" commit -qm Seed || exit 1
git -C "$rig" remote add origin "$remote" && git -C "$rig" push -q origin main || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
checkout() { /bin/bash -c '. "$1/lib/worktree.sh"; bf_worktree_run "$2" "$3" "$4" main "$5"' _ "$T_ROOT" "$rig" "$base" "$run" "$start" 2>/dev/null; }
tree="$(checkout)" || exit 1
mkdir -p "$tree/src" && echo value > "$tree/src/value.txt"
git -C "$tree" add . && git -C "$tree" commit -qm Implement || exit 1
head="$(git -C "$tree" rev-parse HEAD)"

bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo "$@"; }
meta() { jq -r --arg id "$1" --arg k "$2" '.[$id].metadata[$k] // empty' "$BF_FIXTURE_DB"; }
state() { jq -r '."demo-run" | "\(.status)/\(.metadata["bf.phase"])"' "$BF_FIXTURE_DB"; }
patch() { jq "$@" "$BF_FIXTURE_DB" > "$S/db" && mv -f "$S/db" "$BF_FIXTURE_DB"; }
origin() { git -C "$remote" rev-parse "refs/heads/$branch"; }
drafts() { awk '$2 == "POST" && $3 ~ /widgets\/pulls$/ {n++} END {print n+0}' "$S/forge/calls" 2>/dev/null || echo 0; }
answer() { jq -r '"\(.alreadyPublished)/\(.abortedRound)/\(.publishedHead)"' <<< "$T_OUT"; }
pull() { # NUMBER SHA — one open pull request of the run branch
  jq -nc --argjson n "$1" --arg sha "$2" --arg ref "$branch" '{number: $n, title: "Demo", state: "open", merged_at: null, draft: true, body: "Text.",
    head: {ref: $ref, sha: $sha}, base: {ref: "main"}, html_url: "https://github.com/example-org/widgets/pull/\($n)"}'
}
answers() { # SHA — what the forge says about the run's change
  { printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n'; pull 7 "$1"; } > "$S/responses/change-7.http"
  { printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n'; pull 10 "$1" | jq -c '[.]'; } > "$S/responses/list-10.http"
}
receipt() { # BEAD SHA
  jq -n --arg tree "$tree" --arg id "$1" --arg sha "$2" --arg branch "$branch" '{run_id: "demo-run", bead_id: $id, worktree: $tree, branch: $branch,
    commits: [{sha: $sha}], summary: "Implemented.", acceptance: [{criterion: "Value exists", evidence: "src/value.txt"}]}' > "$S/receipts/$1.json"
}
gate() { # BEAD — Solo's gate
  GC_BEAD_ID="$1" ruby --disable-gems "$T_ROOT/lib/pipeline-final.rb" "$city" demo "$rig" "$base" "$run" solo "$S/receipts/$1.json"
}
cut_gate() { GC_BIN="$S/$1" gate "$2"; }
back_to() { git -C "$tree" reset -q --hard "$1" && git -C "$tree" clean -qfd; }

# --- The first publication. Solo's work is committed; nothing is published.
building() {
  checkout > /dev/null || exit 1 # an ordinary abort removed it
  back_to "$head"
  git -C "$remote" update-ref -d "refs/heads/$branch" 2>/dev/null
  git -C "$rig" update-ref -d "refs/remotes/origin/$branch" 2>/dev/null
  rm -f "$S/checks" "$S/forge/"*
  answers "$head"
  receipt demo-solo "$head"
  jq -n --arg start "$start" '{"demo-run": {id: "demo-run", title: "Feature: demo", status: "open", issue_type: "convoy", metadata: {
      "bf.flow": "direct", "bf.rig": "demo", "bf.mode": "manual", "bf.phase": "implementing", "bf.spec_dir": "specs/demo", "bf.target": "main",
      "bf.start_commit": $start, "bf.implementation_base": $start, "bf.tester": "false", "bf.plan_generation": "0", "bf.build_workflow": "demo-flow",
      "bf.forge": "github", "bf.forge_host": "fixture.invalid", "bf.forge_repo": "example-org/widgets"}},
    "demo-flow": {id: "demo-flow", status: "open", metadata: {"gc.kind": "workflow", "gc.formula_name": "bulletfarm-direct"}},
    "demo-solo": {id: "demo-solo", status: "closed", metadata: {"bf.run_id": "demo-run", "bf.role": "solo", "gc.attempt": "1", "gc.root_bead_id": "demo-flow"}}}' > "$BF_FIXTURE_DB"
}

# 1. Recorded, not closed.
building
t_status 'the gate is cut off before it closes the run' 75 cut_gate no-close demo-solo
t_eq 'the run is published and still open' "open/draft/$head/$head" "$(state)/$(meta demo-run bf.published_head)/$(origin)"
cp -f "$BF_FIXTURE_DB" "$S/open.json"; rm -f "$S/checks"
t_status 'the next gate recognises it' 0 gate demo-solo
t_eq 'and closes the run' closed/draft "$(state)"
t_eq 'without checks or a second draft' "no/1" "$([ -e "$S/checks" ] && echo yes || echo no)/$(drafts)"

cp -f "$S/open.json" "$BF_FIXTURE_DB"
t_status 'resume waits while Gas City finishes the step' 1 bf resume "$run" --json
t_contains 'and says so' 'Gas City is still finishing this run' "$T_OUT"
patch '."demo-flow".status = "closed"'; cp -f "$BF_FIXTURE_DB" "$S/stopped.json"
t_status 'resume closes the run' 0 bf resume "$run" --json
t_eq 'with no agent' "publish/false/closed/draft" "$(jq -r '"\(.resumed)/\(.spends_tokens)"' <<< "$T_OUT")/$(state)"
t_status 'resuming again finds a finished run' 1 bf resume "$run" --json

cp -f "$S/open.json" "$BF_FIXTURE_DB"
t_status 'abort does not call a published run aborted' 0 bf abort "$run" --json
t_eq 'it names the change' "true/null/$head" "$(answer)"
t_eq 'the run is finished' "closed/draft/" "$(state)/$(meta demo-run bf.abort_requested)"
t_eq 'and keeps its checkout' "$head" "$(git -C "$tree" rev-parse HEAD)"
t_status 'aborting again' 1 bf abort "$run" --json
t_contains 'finds it finished' 'run already finished' "$T_OUT"
# An older pack did mark it aborted.
cp -f "$S/open.json" "$BF_FIXTURE_DB"
patch '."demo-run" |= (.status = "closed" | .metadata += {"bf.phase": "aborted", "bf.abort_requested": "true", "bf.abort_finished": "true"})'
t_status 'aborting again repairs what an older pack recorded' 0 bf abort "$run"
t_contains 'in words' "had already published its change https://github.com/example-org/widgets/pull/10 at ${head:0:12}. It is finished, not aborted." "$T_OUT"
t_eq 'the run is finished' closed/draft "$(state)"

cp -f "$S/stopped.json" "$BF_FIXTURE_DB"
t_status 'rework starts from the published revision' 0 bf rework "$run" --note 'Explain the value' --json
t_eq 'as the first round' "open/implementing/1/$head" "$(state)/$(meta demo-run bf.rework_generation)/$(meta demo-run bf.rework_base)"

# 2. Pushed and opened, not recorded.
building
t_status 'the gate is cut off before it records the publication' 75 cut_gate no-record demo-solo
t_eq 'origin has it, the run does not' "$head//$head" "$(origin)/$(meta demo-run bf.published_head)/$(meta demo-run bf.publishing_head)"
cp -f "$BF_FIXTURE_DB" "$S/unrecorded.json"
t_status 'abort asks the forge first' 1 env BF_FAKE_SCENARIO=away "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo abort "$run" --json
t_contains 'and does not guess' 'Abort the run again once origin and the forge answer' "$T_OUT"
t_eq 'the run is not marked aborted' open/implementing "$(state)"
t_status 'abort finds the publication' 0 bf abort "$run" --json
t_eq 'and records it' "true/null/$head" "$(answer)"
t_eq 'with its change' "closed/draft/$head/10/" "$(state)/$(meta demo-run bf.published_head)/$(meta demo-run bf.pr_number)/$(meta demo-run bf.publishing_head)"
t_status 'the run can be reworked' 0 bf rework "$run" --note 'Explain the value' --json

# A commit someone else pushed on top is not this run's publication.
cp -f "$S/unrecorded.json" "$BF_FIXTURE_DB"; back_to "$head"
git clone -q "$remote" "$S/peer" -b "$branch" && echo theirs > "$S/peer/theirs" && git -C "$S/peer" add . &&
  git -C "$S/peer" commit -qm Theirs && git -C "$S/peer" push -q origin "$branch" || exit 1
theirs="$(origin)"; answers "$theirs"
t_status 'abort with a foreign commit on the branch' 0 bf abort "$run" --json
t_eq 'is an ordinary abort' closed/aborted "$(state)"

# --- A rework of a finished run, whose new head was pushed and not recorded.
reworked() {
  building
  git -C "$tree" push -q origin "$head:refs/heads/$branch" || exit 1
  patch --arg head "$head" '."demo-run" |= (.status = "closed" | .metadata += {"bf.phase": "draft", "bf.published_head": $head, "bf.verified_head": $head,
    "bf.pr_number": "7", "bf.pr_url": "https://github.com/example-org/widgets/pull/7"})'
  cp -f "$BF_FIXTURE_DB" "$S/finished.json"
  bf rework "$run" --note 'Explain the value' --json > /dev/null 2>&1 || exit 1
  echo better > "$tree/src/value.txt" && git -C "$tree" commit -qam Rework || exit 1
  second="$(git -C "$tree" rev-parse HEAD)"
  receipt demo-again "$second"
  patch --arg root "$(meta demo-run bf.build_workflow)" '."demo-again" = {id: "demo-again", status: "closed",
    metadata: {"bf.run_id": "demo-run", "bf.role": "solo", "gc.attempt": "1", "gc.root_bead_id": $root}}'
  t_status 'the gate of a rework is cut off before it records the new head' 75 cut_gate no-record demo-again
  t_eq 'origin is ahead of the record' "$second/$head" "$(origin)/$(meta demo-run bf.published_head)"
  answers "$second"
}
reworked
cp -f "$BF_FIXTURE_DB" "$S/ahead.json"
# The next attempt committed more before its gate ran.
echo best > "$tree/src/value.txt" && git -C "$tree" commit -qam 'Rework more' || exit 1
third="$(git -C "$tree" rev-parse HEAD)"; receipt demo-again "$third"
t_status 'the next gate accepts the head it pushed itself' 0 gate demo-again
t_eq 'and records the new one' "closed/draft/$third/$third/" "$(state)/$(meta demo-run bf.published_head)/$(origin)/$(meta demo-run bf.publishing_head)"

reworked
t_status 'abort of that rework' 0 bf abort "$run" --json
t_eq 'finishes it at the pushed revision' "true/null/$second" "$(answer)"
t_eq 'the round stays' "closed/draft/$second/1/" "$(state)/$(meta demo-run bf.published_head)/$(meta demo-run bf.rework_generation)/$(meta demo-run bf.round_aborted)"
t_status 'another rework starts' 0 bf rework "$run" --note 'Explain it better' --json
t_eq 'from it' "$second/2" "$(meta demo-run bf.rework_base)/$(meta demo-run bf.rework_generation)"

# An older pack returned the run to the old revision: rework was refused for
# good, because origin is ahead. The receipt names the commit as this run's.
stuck() {
  reworked
  cp -f "$S/finished.json" "$BF_FIXTURE_DB"; back_to "$head"
  mkdir -p "$city/.gc/bulletfarm/receipts/$run"
  cp -f "$S/receipts/demo-again.json" "$city/.gc/bulletfarm/receipts/$run/demo-again.json"
}
stuck
git clone -q "$remote" "$S/target" -b main && echo more > "$S/target/more" && git -C "$S/target" add . &&
  git -C "$S/target" commit -qm More && git -C "$S/target" push -q origin main || exit 1
t_status 'the update check' 0 bf update "$run" --check --json
t_eq 'offers the update' true "$(jq -r .update.available <<< "$T_OUT")"
t_eq 'and only reads' "$head" "$(meta demo-run bf.published_head)"
t_status 'the update repairs the record' 0 bf update "$run" --json
t_eq 'and builds on the published revision' "$second/$second" "$(meta demo-run bf.published_head)/$(meta demo-run bf.update_base)"
stuck
t_status 'the rework repairs the record' 0 bf rework "$run" --note 'Explain it better' --json
t_eq 'and starts from the published revision' "$second/$second/$second" \
  "$(meta demo-run bf.published_head)/$(meta demo-run bf.rework_base)/$(git -C "$tree" rev-parse HEAD)"
stuck
rm -f "$city/.gc/bulletfarm/receipts/$run/demo-again.json"
t_status 'without evidence that the run made the commit' 1 bf rework "$run" --note 'Explain it better' --json
t_contains 'rework is refused as before' 'published branch moved since this run' "$T_OUT"
t_eq 'and nothing is recorded' "$head" "$(meta demo-run bf.published_head)"
t_done
