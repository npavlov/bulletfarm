# Contract: `bulletfarm update RUN` merges the latest target branch into a
# finished run and publishes the result to the same change. A clean merge goes
# to the publication gate with no agent; a conflict goes to the merge step of
# the run's flow. Only that gate pushes, without rewriting the branch, after
# the profile's checks passed. The starting commit stays, a newly approved
# profile comes in, and a run that cannot be updated says why. The check says
# how far the target is ahead, which files both sides change and the base the
# verification belongs to, or why that is unknown. gc is the fixture fake, the
# forge the recorded GitHub fake (GitLab for the check), origin a bare
# repository.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
rig="$S/rig"; city="$S/city"; base="$S/trees"; remote="$S/remote.git"; run=demo-run; branch="bulletfarm/run-$run"
export GIT_CONFIG_GLOBAL="$S/global.gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name Fixture && git config --global user.email fixture@example.invalid
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST BULLETFARM_RIG BULLETFARM_RIG_DIR GC_RIG GC_RIG_ROOT GC_BEAD_ID
export GC_BIN="$T_ROOT/tests/fixtures/pipeline/gc" BF_FIXTURE_DB="$S/beads.json" BULLETFARM_WORKTREE_BASE="$base"
export BF_FORGE_RETRIES=0 BF_FORGE_SLEEP=true
mkdir -p "$S/bin" "$S/forge" "$S/responses"
cp -Rf "$T_ROOT/tests/fixtures/forge/github/." "$S/responses/"
cat > "$S/bin/gh" <<STUB
#!/bin/bash
export BF_FAKE_DIR="$S/responses" BF_FAKE_STATE="$S/forge"
exec "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "\$@"
STUB
sed "s#$S/responses#$S/gitlab#; s#$S/forge#$S/gitlab-calls#" "$S/bin/gh" > "$S/bin/glab"
chmod +x "$S/bin/gh" "$S/bin/glab"
export PATH="$S/bin:$PATH"
mkdir -p "$S/gitlab-calls" && cp -Rf "$T_ROOT/tests/fixtures/forge/gitlab" "$S/gitlab"

profile() { # CHECK — a profile whose one check is CHECK
  printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["src/**"]\n[commands]\ntest="%s"\n' "$1"
}
approve() { shasum -a 256 "$1" | cut -d' ' -f1 > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"; }
git init -q --bare "$remote" && git init -q -b main "$rig" || exit 1
mkdir -p "$rig/specs/demo" "$rig/src" "$rig/.bulletfarm" "$city/.gc/bulletfarm/profiles/demo"
echo 'A feature' > "$rig/specs/demo/source.md"
echo one > "$rig/src/shared.txt"
profile "echo old >> $S/checks; test ! -f src/broken" > "$rig/.bulletfarm/profile.toml"
approve "$rig/.bulletfarm/profile.toml"
pin="$(cat "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256")"
git -C "$rig" add . && git -C "$rig" commit -qm Seed || exit 1
git -C "$rig" remote add origin "$remote" && git -C "$rig" push -q origin main || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
tree="$(/bin/bash -c '. "$1/lib/worktree.sh"; bf_worktree_run "$2" "$3" "$4" main "$5"' _ "$T_ROOT" "$rig" "$base" "$run" "$start" 2>/dev/null)" || exit 1
echo value > "$tree/src/value.txt"
git -C "$tree" add . && git -C "$tree" commit -qm Implement && git -C "$tree" push -q origin "HEAD:refs/heads/$branch" || exit 1
head="$(git -C "$tree" rev-parse HEAD)"
git clone -q "$remote" "$S/peer" -b main || exit 1

bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo "$@"; }
meta() { jq -r --arg id "$1" --arg k "$2" '.[$id].metadata[$k] // empty' "$BF_FIXTURE_DB"; }
status() { jq -r --arg id "$1" '.[$id].status // empty' "$BF_FIXTURE_DB"; }
patch() { jq "$@" "$BF_FIXTURE_DB" > "$S/db" && mv -f "$S/db" "$BF_FIXTURE_DB"; }
origin() { git -C "$remote" rev-parse "refs/heads/$1"; }
in_tree() { git -C "$tree" "$@"; }
check() { bf update "$run" --check --json; }
advance() { # FILE TEXT — another change lands on the target branch
  mkdir -p "$(dirname "$S/peer/$1")"; echo "$2" > "$S/peer/$1"
  git -C "$S/peer" add . && git -C "$S/peer" commit -qm "Change $1" && git -C "$S/peer" push -q origin main || exit 1
  target="$(git -C "$S/peer" rev-parse HEAD)"
}
change() { # STATE [HEAD] — the forge's answer for the run's change
  local state="$1" merged=null
  [ "$state" != merged ] || { state=closed; merged='"2026-11-30T11:00:00Z"'; }
  { printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n'
    jq -nc --arg s "$state" --argjson m "$merged" --arg sha "${2:-$(origin "$branch")}" --arg ref "$branch" '{number: 7, title: "Demo", state: $s, merged_at: $m, draft: true, body: "Written by a person.",
      head: {ref: $ref, sha: $sha}, base: {ref: "main"}, html_url: "https://github.com/example-org/widgets/pull/7"}'
  } > "$S/responses/change.http"
}
{ grep -v 'widgets/pulls/7 ' "$T_ROOT/tests/fixtures/forge/github/routes"
  printf 'GET repos/example-org/widgets/pulls/7 change.http\nPATCH repos/example-org/widgets/pulls/7 change.http\n'; } > "$S/responses/routes"
calls() { awk -v m="$1" '$2 == m && $3 ~ /pulls/ {n++} END {print n+0}' "$S/forge/calls" 2>/dev/null || echo 0; }
# The run as its first publication left it.
finished() { # FLOW
  in_tree merge --abort 2>/dev/null; in_tree reset -q --hard "$head"; in_tree clean -qfd
  git -C "$remote" update-ref "refs/heads/$branch" "$head"
  change open
  rm -f "$S/checks"
  jq -n --arg start "$start" --arg head "$head" --arg pin "$pin" --arg flow "$1" '{"demo-run": {id: "demo-run", title: "Feature: demo",
    status: "closed", issue_type: "convoy", metadata: {"bf.flow": $flow, "bf.rig": "demo", "bf.mode": "manual", "bf.phase": "draft",
    "bf.spec_dir": "specs/demo", "bf.target": "main", "bf.start_commit": $start, "bf.implementation_base": $start, "bf.tester": "false",
    "bf.plan_generation": "0", "bf.profile_sha256": $pin, "bf.published_head": $head, "bf.pr_number": "7",
    "bf.pr_url": "https://github.com/example-org/widgets/pull/7", "bf.forge": "github", "bf.forge_host": "fixture.invalid",
    "bf.forge_repo": "example-org/widgets", "bf.build_workflow": "demo-old"}}}' > "$BF_FIXTURE_DB"
}
gate() { # ROLE STEP — as gc runs it
  GC_BEAD_ID="$(meta demo-run bf.build_workflow)-$2" /bin/bash "$T_ROOT/lib/final-gate.sh" verify "$city" demo "$rig" "$base" "$run" "$1"
}
fail_step() { # STEP
  patch --arg root "$(meta demo-run bf.build_workflow)" --arg step "$1" '.[$root].status = "closed" | .[$root].metadata["gc.outcome"] = "fail" |
    .["\($root)-control"] = {id: "\($root)-control", status: "closed", closed_at: "2026-12-08T10:00:00Z",
      metadata: {"gc.kind": "ralph", "gc.root_bead_id": $root, "gc.step_id": $step, "gc.outcome": "fail"}}'
}

# --- Nothing to update.
finished direct
t_status 'a current run' 0 check
t_eq 'is not behind and offers no update' '0/false/same' "$(jq -r '"\(.behind)/\(.update.available)/\(.profileChange)"' <<< "$T_OUT")"
t_contains 'says why' 'already contains the latest main' "$T_OUT"
t_eq 'its local build may start' true "$(jq -r .localBuild.available <<< "$T_OUT")"
t_status 'update refuses it' 1 bf update "$run" --json
t_contains 'with the same reason' 'already contains the latest main' "$T_OUT"

# --- A clean merge, published by the gate with no agent.
advance src/target.txt B
t_status 'a run behind its target' 0 check
t_eq 'says how far and offers the update' '1/true' "$(jq -r '"\(.behind)/\(.update.available)"' <<< "$T_OUT")"
t_eq 'checking reopened nothing' closed "$(status demo-run)"
t_eq 'the base it was verified on; no file in common' "$start/0/[]" "$(jq -r '"\(.verifiedBase)/\(.sameFileCount)/\(.sameFiles)"' <<< "$T_OUT")"
t_status 'in words' 0 bf update "$run" --check
t_contains 'how far' 'Run demo-run: 1 commit behind main' "$T_OUT"
t_contains 'no file in common' 'Same files: none' "$T_OUT"
t_contains 'what the verification is worth' "Verification: belongs to the older base ${start:0:12}, not to main as it is now" "$T_OUT"
git -C "$rig" remote set-url origin "$S/absent.git"
t_status 'origin cannot be read' 0 check
t_eq 'how far is unknown, not the last known answer' 'null/null/false' "$(jq -r '"\(.behind)/\(.targetCommit)/\(.update.available)"' <<< "$T_OUT")"
t_contains 'with the reason' 'main could not be fetched from origin' "$(jq -r .behindUnknown <<< "$T_OUT")"
git -C "$rig" remote set-url origin "$remote"
t_status 'clean update' 0 bf update "$run" --json
t_eq 'without tokens' clean/false/1 "$(jq -r '"\(.merge)/\(.spendsTokens)/\(.behind)"' <<< "$T_OUT")"
t_eq 'the run is open and updating' open/updating "$(status demo-run)/$(meta demo-run bf.phase)"
root="$(meta demo-run bf.build_workflow)"
t_eq 'the publication workflow is current' bulletfarm-publish "$(meta "$root" gc.formula_name)"
t_eq 'its parked step was released to the gate' closed "$(status "$root-publish")"
t_eq 'the verb pushed nothing and ran no check' "$head/no" "$(origin "$branch")/$([ -e "$S/checks" ] && echo yes || echo no)"
t_eq 'the update is on record' "$head/$target" "$(meta demo-run-update-1 bf.update_base)/$(meta demo-run-update-1 bf.update_target)"
t_status 'the same request again changes nothing' 0 bf update "$run" --json
t_eq 'one workflow' "$root" "$(meta demo-run bf.build_workflow)"
t_status 'an open run offers no update' 0 check
t_contains 'and says why' 'the run is open (updating)' "$T_OUT"
merged="$(in_tree rev-parse HEAD)"
t_status 'the gate publishes' 0 gate publisher publish
t_eq 'the checks ran' old "$(cat "$S/checks")"
t_eq 'the merge was pushed' "$merged" "$(origin "$branch")"
t_status 'on top of the published commit' 0 git -C "$remote" merge-base --is-ancestor "$head" "$merged"
t_eq 'no second draft; the description was refreshed' 0/1 "$(calls POST)/$(calls PATCH)"
t_eq 'the run is finished at the merge' "closed/draft/$merged" "$(status demo-run)/$(meta demo-run bf.phase)/$(meta demo-run bf.published_head)"
t_eq 'the starting commit stays' "$start" "$(meta demo-run bf.start_commit)"
t_eq 'changed files are the run'\''s own' 'src/value.txt' "$(bf changes "$run" --json | jq -r '[.files[].path] | join(",")')"
t_eq 'main was not pushed' "$target" "$(origin main)"
change open
t_status 'nothing is left to update' 1 bf update "$run" --json

# --- Aborting an update leaves the published revision and allows another one.
finished direct
t_status 'an update to abort' 0 bf update "$run" --json
root="$(meta demo-run bf.build_workflow)"
t_status 'abort it' 0 bf abort "$run" --json
t_eq 'names the round' 'update 1' "$(jq -r .abortedRound <<< "$T_OUT")"
t_eq 'the run is finished at its published revision' "closed/draft/$head/demo-old" \
  "$(status demo-run)/$(meta demo-run bf.phase)/$(meta demo-run bf.published_head)/$(meta demo-run bf.build_workflow)"
t_eq 'with the profile that revision has' "$pin" "$(meta demo-run bf.profile_sha256)"
t_eq 'its workflow is canceled' closed/canceled "$(status "$root")/$(meta "$root" gc.outcome)"
t_eq 'the checkout is back' "$head/" "$(in_tree rev-parse HEAD)/$(in_tree status --porcelain)"
t_status 'another update starts' 0 bf update "$run" --json
t_eq 'as a new round' 2 "$(meta demo-run bf.update_generation)"
t_eq 'without the old note' '' "$(meta demo-run bf.round_aborted)"

# --- An interrupted start continues instead of merging twice.
finished direct
cat > "$S/broken-gc" <<STUB
#!/bin/bash
case " \$* " in *" formula cook "*) echo 'gc: store unavailable' >&2; exit 1 ;; esac
exec "$GC_BIN" "\$@"
STUB
chmod +x "$S/broken-gc"
t_status 'the workflow cannot be created' 1 env GC_BIN="$S/broken-gc" "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo update "$run" --json
t_eq 'the run stays finished' closed/draft "$(status demo-run)/$(meta demo-run bf.phase)"
merged="$(in_tree rev-parse HEAD)"
t_status 'repeating the update continues it' 0 bf update "$run" --json
t_eq 'with the same merge' "$merged" "$(meta demo-run bf.verified_head)"

# --- A failed check publishes nothing; the merge is repaired by the agent or by hand.
finished direct
advance src/broken yes
t_status 'update to a broken target' 0 bf update "$run" --json
t_status 'the gate rejects the merged revision' 1 gate publisher publish
t_eq 'nothing was pushed and it is not verified' "$head/" "$(origin "$branch")/$(meta demo-run bf.verified_head)"
fail_step publish
t_status 'resume' 0 bf resume "$run" --json
t_eq 'gives the merge to the agent' merge/true "$(jq -r '"\(.resumed)/\(.spends_tokens)"' <<< "$T_OUT")"
root="$(meta demo-run bf.build_workflow)"
t_eq 'to Solo, in the merge workflow' bulletfarm-update/demo/bulletfarm.solo "$(meta "$root" gc.formula_name)/$(meta "$root" gc.var.resolver)"
fail_step resolve
in_tree rm -q src/broken && in_tree commit -qm 'Repair by hand' || exit 1
t_status 'resume after a repair by hand' 0 bf resume "$run" --json
t_eq 'needs no agent' publish/false "$(jq -r '"\(.resumed)/\(.spends_tokens)"' <<< "$T_OUT")"
t_status 'and publishes it' 0 gate publisher publish
t_eq 'the repair is the published revision' "$(in_tree rev-parse HEAD)" "$(origin "$branch")"
git -C "$S/peer" rm -q src/broken && git -C "$S/peer" commit -qm Fixed && git -C "$S/peer" push -q origin main || exit 1

# --- A conflict goes to the merge step; only its gate publishes.
advance src/value.txt theirs
finished direct
t_eq 'a file both sides change is named' '1 src/value.txt' "$(check | jq -r '"\(.sameFileCount) \(.sameFiles | join(","))"')"
# The same answer for a change on GitLab.
{ printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n'
  jq -nc --arg sha "$head" --arg ref "$branch" '{iid: 7, title: "Demo", state: "opened", draft: true, author: {username: "bob-dev"}, labels: [],
    updated_at: "2026-11-30T10:00:00Z", source_branch: $ref, target_branch: "main", sha: $sha, web_url: "https://gitlab.com/example-group/tools/widgets/-/merge_requests/7"}'
} > "$S/gitlab/mr-7.http"
patch '."demo-run".metadata += {"bf.forge": "gitlab", "bf.forge_repo": "example-group/tools/widgets", "bf.forge_host": "gitlab.com"}'
t_status 'a run on GitLab' 0 check
t_eq 'says the same' 'open/1 src/value.txt/true' "$(jq -r '"\(.changeState)/\(.sameFileCount) \(.sameFiles | join(","))/\(.update.available)"' <<< "$T_OUT")"
finished direct
t_status 'conflicting update' 0 bf update "$run" --json
t_eq 'spends tokens' conflict/true "$(jq -r '"\(.merge)/\(.spendsTokens)"' <<< "$T_OUT")"
root="$(meta demo-run bf.build_workflow)"
t_eq 'the merge workflow is current' bulletfarm-update "$(meta "$root" gc.formula_name)"
t_status 'an unresolved merge is rejected' 1 gate resolver resolve
t_contains 'and named' 'not committed' "$T_OUT"
echo both > "$tree/src/value.txt"; in_tree add . && in_tree commit -qm Resolved || exit 1
profile true > "$tree/.bulletfarm/profile.toml"; in_tree commit -qam 'Easier checks' || exit 1
t_status 'a resolver cannot replace the profile' 1 gate resolver resolve
t_contains 'says so' 'differs from the merged profile' "$T_OUT"
in_tree reset -q --hard HEAD^
in_tree branch -q keep && in_tree reset -q --hard "$target"
t_status 'nor drop the published revision' 1 gate resolver resolve
t_contains 'says so too' 'lost the published revision' "$T_OUT"
in_tree reset -q --hard keep && in_tree branch -qD keep
t_status 'the resolved merge is published' 0 gate resolver resolve
t_eq 'to the same change' "$(in_tree rev-parse HEAD)/closed/draft/0" "$(origin "$branch")/$(status demo-run)/$(meta demo-run bf.phase)/$(calls POST)"

# --- A newly approved profile.
cp -f "$S/peer/.bulletfarm/profile.toml" "$S/old-profile"
git -C "$S/peer" rm -q src/value.txt && git -C "$S/peer" commit -qm 'No value' && git -C "$S/peer" push -q origin main || exit 1
profile "echo new >> $S/checks" > "$S/new-profile"
approve "$S/new-profile"; new_pin="$(cat "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256")"
finished direct
t_eq 'an approved profile not on the target is named' not_on_target "$(check | jq -r .profileChange)"
advance .bulletfarm/profile.toml "$(cat "$S/new-profile")"
t_eq 'once there, an update brings it in' incoming/true "$(check | jq -r '"\(.profileChange)/\(.update.available)"')"
t_status 'update with the new profile' 0 bf update "$run" --json
t_status 'published' 0 gate publisher publish
t_eq 'the new checks ran' new "$(cat "$S/checks")"
t_eq 'the run keeps the new profile; the record the old one' "$new_pin/$pin" "$(meta demo-run bf.profile_sha256)/$(meta demo-run-update-1 bf.previous_profile_sha256)"
finished direct
advance .bulletfarm/profile.toml "$(profile 'echo unapproved')"
t_status 'a target with an unapproved profile is refused' 1 bf update "$run" --json
t_contains 'naming what to do' 'commit and push the approved .bulletfarm/profile.toml to main' "$T_OUT"
t_eq 'nothing changed' "closed/$head" "$(status demo-run)/$(in_tree rev-parse HEAD)"
advance .bulletfarm/profile.toml "$(cat "$S/new-profile")"

# --- A full run: the Integrator resolves, and the accepted design stays.
finished full
mkdir -p "$S/design"; printf '# Design\n\nDo it.\n\n```bulletfarm-plan\n%s\n```\n' \
  '{"schema":2,"token_budget":10,"not_needed":[],"units":[{"id":"gone","title":"Gone","surface":["src/never/*.txt"],"acceptance":["Value exists"],"needs":[],"role":"backend","tester":false}]}' > "$tree/specs/demo/design.md"
in_tree add . && in_tree commit -qm Design && in_tree push -q origin "+HEAD:refs/heads/$branch" || exit 1
full_head="$(in_tree rev-parse HEAD)"; change open
patch --arg head "$full_head" --arg d "$(shasum -a 256 "$tree/specs/demo/design.md" | cut -d' ' -f1)" \
  '."demo-run".metadata += {"bf.published_head": $head, "bf.design_sha256": $d, "bf.crew_policy": "specialists"}'
advance src/shared.txt two
t_status 'update a full run' 0 bf update "$run" --json
t_status 'published though a unit'\''s paths are gone' 0 gate publisher publish
t_eq 'its criteria are on record' 'Value exists' "$(meta demo-run bf.verification | jq -r '.criteria[0].criterion')"
change open
advance specs/demo/design.md 'Another design'
t_status 'a target that conflicts with the design is refused' 1 bf update "$run" --json
t_contains 'says so' "changes the run's accepted design" "$T_OUT"
t_eq 'the merge was taken back' "$(origin "$branch")/" "$(in_tree rev-parse HEAD)/$(in_tree status --porcelain)"
git -C "$S/peer" rm -q specs/demo/design.md && git -C "$S/peer" commit -qm 'No design' && git -C "$S/peer" push -q origin main || exit 1

# --- Runs that cannot be updated.
refused() { # NAME REASON
  t_status "$1 is refused" 1 bf update "$run" --json
  t_contains "$1: why" "$2" "$T_OUT"
  t_contains "$1: the check agrees" "$2" "$(check)"
}
finished direct; patch '."demo-run" |= (.status = "open" | .metadata["bf.phase"] = "implementing")'
refused 'a run at work' 'open (implementing)'
finished direct; patch '."demo-run".metadata["bf.phase"] = "aborted"'
refused 'an aborted run' 'the run was aborted'
finished direct; patch '."demo-run".metadata |= del(.["bf.pr_number"])'
refused 'a run with no change' 'without publishing a change'
finished direct; change merged
refused 'a merged run' 'already merged'
t_contains 'a merged run has no local build' 'its change is merged; run the project from main instead' "$(check | jq -r .localBuild.reason)"
finished direct; change closed
refused 'a closed change' 'closed without merging'
t_eq 'its local build may still start' true "$(check | jq -r .localBuild.available)"
finished direct; change open "$start"
refused 'a change someone else pushed to' 'did not publish'
finished direct; echo edits > "$tree/edits"
t_status 'local edits are refused' 1 bf update "$run" --json
t_eq 'and kept' edits "$(cat "$tree/edits")"
t_contains 'the check names them' 'were not published' "$(check | jq -r .update.reason)"
finished direct; rm -f "$S/responses/change.http"
t_status 'an unreadable forge refuses the update' 1 bf update "$run" --json
t_contains 'naming the forge' 'could not be read from the forge' "$T_OUT"
t_eq 'but not the local build' true "$(check | jq -r .localBuild.available)"
change open; git -C "$rig" worktree remove --force "$tree"
t_contains 'no local build without a worktree' 'worktree was removed' "$(check | jq -r .localBuild.reason)"
t_status 'one run is required' 2 bf update --json
t_done
