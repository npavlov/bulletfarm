# The project's CI results on a published run: `checks`, `show`, the Harvest of
# `status`, and the rework that takes the failures to the Architect or Solo.
. "$(dirname "$0")/../helpers.sh"
t_scratch
. "$T_ROOT/tests/fixtures/pipeline/rework-setup.sh"
export BF_FAKE_DIR="$T_SCRATCH/github" BF_FAKE_STATE="$T_SCRATCH/forge-calls" BF_FAKE_SCENARIO=checks_failed
mkdir -p "$T_SCRATCH/bin"
cp -R "$T_ROOT/tests/fixtures/forge/github" "$BF_FAKE_DIR"
ln -s "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "$T_SCRATCH/bin/gh"
export PATH="$T_SCRATCH/bin:$PATH"
sed -i.bak "s/3f1c2b7e9a0d4c5b6e7f8a9b0c1d2e3f4a5b6c7d/$sha/g" "$BF_FAKE_DIR"/checks-*.http
bf() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo "$@"; }
# scenario NAME — a forge that answers NAME from its first response.
scenario() { BF_FAKE_SCENARIO="$1"; rm -rf "$BF_FAKE_STATE"; mkdir -p "$BF_FAKE_STATE"; : > "$BF_FAKE_STATE/calls"; }
reset_source direct

scenario checks_failed
t_status 'checks of one run' 0 bf checks demo-run
t_contains 'state, revision and counts' "Checks failing on $(printf '%.12s' "$sha"): 1 failed, 2 passed, 1 skipped" "$T_OUT"
t_contains 'a failed check with its link' 'CI  failed  lint (CI)  required
  2 issues found
  https://github.com/example-org/widgets/actions/runs/900/job/9002' "$T_OUT"
scenario checks_failed
t_status 'checks as JSON' 0 bf checks demo-run --json
t_eq 'bound to the published revision' "$sha failed lint" "$(jq -r '[.headSha, .checksState, .checks[0].name] | join(" ")' <<< "$T_OUT")"
scenario checks_none
t_status 'no checks' 0 bf checks demo-run
t_contains 'no checks is its own answer' 'No checks reported' "$T_OUT"
t_contains 'a change that moved on says so' 'The change has moved to 8b2e4d6f0a1c' "$T_OUT"
scenario checks_forbidden
t_status 'an unreadable forge is an answer' 0 bf checks demo-run --json
t_eq 'unknown with its reason, never passed' 'unknown auth' "$(jq -r '[.checksState, .unavailable.kind] | join(" ")' <<< "$T_OUT")"
scenario checks_limited
t_status 'a rate limit is reported at once' 0 bf checks demo-run --json
t_eq 'rate limited' 'unknown rate_limited' "$(jq -r '[.checksState, .unavailable.kind] | join(" ")' <<< "$T_OUT")"
t_status 'unknown run' 1 bf checks demo-missing

# --- the list: one forge request however many runs.
jq --arg sha "$sha" '."demo-two" = (."demo-run" | .id = "demo-two" | .closed_at = "2026-11-02T00:00:00Z" | .metadata["bf.pr_number"] = 8
    | .metadata["bf.published_head"] = "8b2e4d6f0a1c3e5a7c9e1b3d5f7a9c1e3b5d7f9a") | ."demo-run".closed_at = "2026-11-03T00:00:00Z"
  | ."demo-draft" = {id: "demo-draft", status: "closed", issue_type: "convoy", metadata: {"bf.rig": "demo", "bf.flow": "full"}}' "$BF_FIXTURE_DB" > "$BF_FIXTURE_DB.tmp" && mv -f "$BF_FIXTURE_DB.tmp" "$BF_FIXTURE_DB"
scenario checks_many
t_status 'checks of finished runs' 0 bf checks --json
t_eq 'newest first, published runs only' 'demo-run failed,demo-two passed' "$(jq -r '[.runs[] | "\(.runId) \(.checksState)"] | join(",")' <<< "$T_OUT")"
t_eq 'one request' 1 "$(wc -l < "$BF_FAKE_STATE/calls" | tr -d ' ')"
scenario checks_limited
t_status 'the list without an answer' 0 bf checks --json
t_eq 'every run is unknown' 'unknown unknown' "$(jq -r '[.runs[].checksState] | join(" ")' <<< "$T_OUT")"

# --- show and the Harvest.
export BULLETFARM_CC_BIN="$T_SCRATCH/cc"
cat > "$BULLETFARM_CC_BIN" <<FAKE
#!/bin/bash
run='{"id":"demo-run","title":"Export","status":"closed","kind":"feature","phase":"draft","publishedHead":"$sha","progress":{"closed":1,"total":1},"source":"specs/demo"}'
case " \$* " in
  *" --finished "*) printf '{"runs":[%s]}\n' "\$run" ;;
  *" demo-run "*) printf '{"run":%s,"units":[],"phase":"draft","flow":"direct","proposalUrl":"https://github.com/example-org/widgets/pull/7","publishedHead":"$sha"}\n' "\$run" ;;
  *) echo '{"runs":[]}' ;;
esac
FAKE
chmod +x "$BULLETFARM_CC_BIN"
scenario checks_failed
t_status 'show a harvested run whose CI fails' 0 bf show demo-run
t_contains 'the header does not look finished' 'demo-run  Export  [Harvested, checks failing]' "$T_OUT"
t_contains 'names the check' 'CI  failed  lint (CI)' "$T_OUT"
t_contains 'and the way on' 'Rework: bulletfarm rework demo-run --note TEXT --failing-checks  (spends tokens)' "$T_OUT"
t_contains 'the target branch cannot be read: said, not guessed' 'Whether the target branch has moved is unknown: main could not be fetched' "$T_OUT"
tip="$(git -C "$rig" -c user.name=Fixture -c user.email=fixture@example.invalid commit-tree -p "$sha" -m Moved "$sha^{tree}")"
git -C "$rig" push -q origin "$tip:refs/heads/main" || exit 1
scenario checks_failed
t_status 'show a run its target has moved past' 0 bf show demo-run
t_contains 'how far, and no file in common' "main is 1 commit ahead of this run. They change none of the run's files." "$T_OUT"
t_contains 'the verification is of the older base' "The verification belongs to the older base ${sha:0:12}, not to main as it is now." "$T_OUT"
t_contains 'and what update answers' 'No update: ' "$T_OUT"
scenario checks_forbidden
t_status 'show survives an unreadable forge' 0 bf show demo-run
t_contains 'unknown is said' '[Harvested, checks unknown]' "$T_OUT"
scenario checks_passed
t_status 'show --json carries the checks' 0 bf show demo-run --json
t_eq 'passed' passed "$(jq -r .checks.checksState <<< "$T_OUT")"
scenario checks_many
t_status 'the Harvest' 0 bf status --finished
t_contains 'names the checks' $'specs/demo\tExport\tChecks failing' "$T_OUT"

# --- rework: only on request, only with a failure to show.
rework() { bf rework demo-run "$@" --json; }
scenario checks_passed
t_status 'no failed check, no rework' 1 rework --note 'Fix CI' --failing-checks
t_contains 'says why' 'no check failed on the published revision' "$T_OUT"
scenario checks_forbidden
t_status 'unreadable checks, no rework' 1 rework --note 'Fix CI' --failing-checks
t_contains 'names the cause' 'could not be read' "$T_OUT"
t_eq 'the run stays closed' closed "$(jq -r '."demo-run".status' "$BF_FIXTURE_DB")"
scenario checks_failed
t_status 'rework with the failing checks' 0 rework --note 'Fix CI' --failing-checks
note="$(jq -r '."demo-run".metadata["bf.rework_note"]' "$BF_FIXTURE_DB")"
file="$(ls "$city/.gc/bulletfarm/receipts/demo-run"/checks-*.json)"
t_contains 'the operator note comes first' 'Fix CI

The operator included the failing checks of https://github.com/example-org/widgets/pull/7' "$note"
t_contains 'the agent is told where' "$file" "$note"
t_eq 'only the failed check' 'lint https://github.com/example-org/widgets/actions/runs/900/job/9002' "$(jq -r '.checks[] | "\(.name) \(.url)"' "$file")"
t_contains 'with the end of its log' 'storage.go:147: unchecked conversion' "$(jq -r '.checks[0].excerpt' "$file")"
t_not_contains 'without credentials' 'example-not-a-real-value' "$(cat "$file")"
scenario checks_passed
t_status 'the same request again resumes it' 0 rework --note 'Fix CI' --failing-checks
t_eq 'with the recorded note' "$note" "$(jq -r '."demo-run".metadata["bf.rework_note"]' "$BF_FIXTURE_DB")"
t_status 'the forge is never written' 1 grep -E ' (PATCH|PUT|DELETE) | POST [^g]' "$BF_FAKE_STATE/calls"
reset_source full
scenario checks_failed
t_status 'a full run takes them to the Architect' 0 rework --note 'Fix CI' --failing-checks
t_contains 'in its planning note' "$(basename "$file" | cut -c1-7)" "$(jq -r '."demo-run-plan-2".metadata["bf.replan_note"]' "$BF_FIXTURE_DB")"
t_done
