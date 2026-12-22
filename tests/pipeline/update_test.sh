# Opt in to the real gc/bd integration: `bulletfarm update` on a finished
# direct run. A clean merge is published by Gas City running the publication
# gate, with no step for an agent. A conflict gives Solo the merge step: an
# unresolved attempt is tried again, a blocked one stops for a person, and
# resuming after a resolution by hand publishes it. Only a local bare remote
# and the offline forge are used, and the test plays the agent.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then
  printf '  skipped live gc fixture (BF_TEST_PIPELINE_LIVE=1 to run)\n'
  t_done
fi
t_scratch
s="$T_SCRATCH"; city="$s/city"; rig="$s/rig"; remote="$s/remote.git"; branch=""
t_claude_trusts "$s/claude-config" "$rig"
export GC_HOME="$s/gc-home" BULLETFARM_WORKTREE_BASE="$s/worktrees" BF_FORGE_RETRIES=0 BF_FORGE_SLEEP=true
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST
mkdir -p "$GC_HOME" "$s/bin" "$s/forge" "$s/responses"
# Never the host's own supervisor: an address nothing listens on.
printf '[supervisor]\nport = %s\n' "$(ruby --disable-gems -rsocket -e 'TCPServer.open("127.0.0.1", 0) { |t| puts t.addr[1] }')" > "$GC_HOME/supervisor.toml"
git init --bare -q "$remote" && git init -q -b main "$rig" || exit 1
git -C "$rig" config user.name Fixture && git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/report" "$rig/src" "$rig/.bulletfarm"
echo 'Report a value.' > "$rig/specs/report/source.md"
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["src/**"]\n[commands]\ntest="test -f src/value"\n' > "$rig/.bulletfarm/profile.toml"
git -C "$rig" add . && git -C "$rig" commit -qm Seed && git -C "$rig" remote add origin "$remote" && git -C "$rig" push -qu origin main || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
cp -Rf "$T_ROOT/tests/fixtures/forge/github/." "$s/responses/"
cat > "$s/bin/gh" <<STUB
#!/bin/bash
[ "\$1" != auth ] || exit 0
export BF_FAKE_DIR="$s/responses" BF_FAKE_STATE="$s/forge"
exec "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "\$@"
STUB
printf '#!/bin/bash\n[ "$*" = "auth status" ]\n' > "$s/bin/claude"
chmod +x "$s/bin/gh" "$s/bin/claude"
t_build_control_center || exit 1
ln -s "$BULLETFARM_CC_BIN" "$s/bin/bulletfarm-cc"
# gc puts bd's directory first on a gate's PATH: it must be the fakes'.
ln -s "$(command -v bd)" "$s/bin/bd"
export PATH="$s/bin:$PATH"
"$T_ROOT/city/create.sh" --city "$city" --rig-name fixture --rig-path "$rig" --default-branch main > "$s/create.log" 2>&1 || { cat "$s/create.log"; exit 1; }
trap 'if [ "${BASH_SUBSHELL:-0}" = 0 ]; then t_stop_city "$city" "$rig"; t_cleanup; fi' EXIT
mkdir -p "$city/.gc/bulletfarm/profiles/fixture"
pin="$(shasum -a 256 "$rig/.bulletfarm/profile.toml" | cut -d' ' -f1)"
echo "$pin" > "$city/.gc/bulletfarm/profiles/fixture/confirmed.sha256"
engine() { gc --city "$city" --rig fixture "$@"; }
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig fixture "$@"; }
field() { engine bd show "$run" --json | jq -r ".[0]$1"; }
change() { # the forge's change, open at the published commit
  { printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n'
    jq -nc --arg sha "$(git -C "$remote" rev-parse "refs/heads/$branch")" --arg ref "$branch" '{number: 7, title: "Report", state: "open", merged_at: null, draft: true, body: "A report.",
      head: {ref: $ref, sha: $sha}, base: {ref: "main"}, html_url: "https://github.com/example-org/widgets/pull/7"}'
  } > "$s/responses/change.http"
}
{ grep -v 'widgets/pulls/7 ' "$T_ROOT/tests/fixtures/forge/github/routes"
  printf 'GET repos/example-org/widgets/pulls/7 change.http\nPATCH repos/example-org/widgets/pulls/7 change.http\n'; } > "$s/responses/routes"
advance() {
  echo "$2" > "$rig/$1"; git -C "$rig" add . && git -C "$rig" commit -qm "Change $1" && git -C "$rig" push -q origin main || exit 1
}
# Run gc's own controls until an agent step is ready, and print its id, or
# until the run's current workflow has closed.
drive() {
  local i rows ids id root step
  for ((i=0; i<120; i++)); do
    root="$(field '.metadata["bf.build_workflow"]' 2>/dev/null)"
    [ "$(engine bd show "$root" --json 2>/dev/null | jq -r '.[0].status')" != closed ] || return 0
    rows="$(engine bd ready --limit 0 --json 2>/dev/null)" || return 1
    step="$(jq -r '[.[] | select((.metadata["gc.routed_to"] // "") | endswith("bulletfarm.solo")) | .id][0] // empty' <<< "$rows")"
    if [ -n "$step" ]; then printf '%s' "$step"; return 0; fi
    ids="$(jq -r '.[] | select(((.metadata["gc.routed_to"] // "") | endswith("core.control-dispatcher")) and (.metadata["gc.kind"] | IN("ralph","workflow-finalize","check","scope-check"))) | .id' <<< "$rows")"
    for id in $ids; do engine convoy control "$id" >/dev/null 2>&1 || true; done
    sleep 0.2
  done
  return 1
}
driven() { t_status "$1" 0 drive; step="$T_OUT"; }

run="$(engine bd create 'Feature: report' --type convoy --silent --metadata "$(jq -nc --arg start "$start" --arg pin "$pin" '{"bf.flow":"direct","bf.rig":"fixture","bf.mode":"automatic",
  "bf.phase":"draft","bf.spec_dir":"specs/report","bf.target":"main","bf.start_commit":$start,"bf.implementation_base":$start,"bf.tester":"false","bf.plan_generation":"0",
  "bf.profile_sha256":$pin,"bf.pr_number":"7","bf.pr_url":"https://github.com/example-org/widgets/pull/7","bf.forge":"github","bf.forge_host":"fixture.invalid","bf.forge_repo":"example-org/widgets"}')")" || exit 1
branch="bulletfarm/run-$run"
tree="$(/bin/bash -c '. "$1/lib/worktree.sh"; bf_worktree_run "$2" "$3" "$4" main "$5"' _ "$T_ROOT" "$rig" "$BULLETFARM_WORKTREE_BASE" "$run" "$start" 2>/dev/null)" || exit 1
mkdir -p "$tree/src" && echo ours > "$tree/src/value" && git -C "$tree" add . && git -C "$tree" commit -qm Implement && git -C "$tree" push -q origin "HEAD:refs/heads/$branch" || exit 1
engine bd update "$run" --set-metadata "bf.published_head=$(git -C "$tree" rev-parse HEAD)" >/dev/null && engine bd close "$run" >/dev/null || exit 1
change

advance src/other other
t_status 'clean update' 0 bf update "$run" --json
t_eq 'no agent needed' false "$(jq -r .spendsTokens <<< "$T_OUT")"
driven 'Gas City runs the publication'
t_eq 'no agent step was ready' '' "$step"
t_eq 'published and closed' "closed/draft/$(git -C "$tree" rev-parse HEAD)" "$(field '.status')/$(field '.metadata["bf.phase"]')/$(git -C "$remote" rev-parse "refs/heads/$branch")"
t_eq 'the starting commit stays' "$start" "$(field '.metadata["bf.start_commit"]')"
change

advance src/value theirs
t_status 'conflicting update' 0 bf update "$run" --json
t_eq 'needs an agent' true "$(jq -r .spendsTokens <<< "$T_OUT")"
driven 'the merge step becomes ready'
t_eq 'for Solo' resolve_merge "$(engine bd show "$step" --json | jq -r '.[0].metadata["bf.action"]')"
first="$step"
engine bd close "$first" >/dev/null
driven 'an unresolved merge is tried again'
t_eq 'as a second attempt' 2 "$(engine bd show "$step" --json | jq -r '.[0].metadata["gc.attempt"]')"
receipt="$(engine bd show "$step" --json | jq -r '.[0].metadata["bf.receipt_dir"]')/$step.json"
jq -n --arg run "$run" --arg bead "$step" --arg tree "$tree" --arg branch "$branch" '{receipt: "bulletfarm/solo/v1", role: "solo", run_id: $run, bead_id: $bead, attempt: 2,
  worktree: $tree, branch: $branch, status: "blocked", summary: "Both sides set the value.", blocked_reason: "src/value: which value is right?"}' > "$receipt"
t_status 'a blocked receipt closes the step' 0 /bin/bash "$T_ROOT/lib/receipt.sh" finish "$city" fixture solo "$receipt" "$run" "$step" 2
driven 'and the workflow ends'
t_eq 'without a third attempt' '' "$step"
shown="$(bf show "$run" --progress-only --json)"
t_eq 'the run offers to finish the merge' merge "$(jq -r '.nextAction.resume.resumeStep' <<< "$shown")"
t_contains 'and shows the question' 'which value is right?' "$(jq -r '.nextAction.failure.error' <<< "$shown")"
echo both > "$tree/src/value" && git -C "$tree" add . && git -C "$tree" commit -qm 'Resolved by hand' || exit 1
t_status 'resume after a resolution by hand' 0 bf resume "$run" --json
t_eq 'needs no agent' publish/false "$(jq -r '"\(.resumed)/\(.spends_tokens)"' <<< "$T_OUT")"
driven 'Gas City publishes it'
t_eq 'to the same change' "closed/$(git -C "$tree" rev-parse HEAD)" "$(field '.status')/$(git -C "$remote" rev-parse "refs/heads/$branch")"
change

advance src/value again
t_status 'another conflicting update' 0 bf update "$run" --json
driven 'its merge step becomes ready'
echo both > "$tree/src/value" && git -C "$tree" add . && git -C "$tree" commit -qm Resolved || exit 1
t_status 'Solo closes the step' 0 /bin/bash "$T_ROOT/lib/budget-finish.sh" "$city" fixture "$run" "$step" pipeline
driven 'and its gate publishes the merge'
t_eq 'to the same change again' "closed/$(git -C "$tree" rev-parse HEAD)" "$(field '.status')/$(git -C "$remote" rev-parse "refs/heads/$branch")"
t_eq 'no second draft was opened' 0 "$(awk '$2 == "POST" && $3 ~ /pulls$/ {n++} END {print n+0}' "$s/forge/calls")"
t_done
