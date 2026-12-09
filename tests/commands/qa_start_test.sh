# Contract: commands/qa checks a finished feature before it records a QA run.
# A start it refuses (here: the published design is not the accepted one, or
# the profile has no preview) records no QA run and leaves no worktree. A
# failure after the QA run is recorded removes the QA checkout, leaves the run
# open and names it with how to retry or abort it, like dispatch. gc is a stub
# that answers from a file and logs its calls; the rig is a scratch repository.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
city="$S/city"; rig="$S/rig"; base="$S/trees"
mkdir -p "$S/bin" "$base"
cat > "$S/bin/gc" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$S/gc.log"
case " \$* " in
  *" bd show "*) jq -c --arg id "\$7" '[.[\$id] // empty]' "$S/beads.json" ;;
  *" bd create "*) echo widget-qa1 ;;
  *" bd list "*"bf.qa_source="*) cat "$S/qa-runs.json" 2>/dev/null || echo '[]' ;;
  *" bd "*) echo '[]' ;;
esac
EOF
chmod +x "$S/bin/gc"

git init -q -b main "$rig"
git -C "$rig" config user.name Example
git -C "$rig" config user.email fixture@example.invalid
mkdir -p "$rig/specs/report" "$rig/.bulletfarm"
printf 'Report the totals.\n' > "$rig/specs/report/spec.md"
printf '# Report design\n' > "$rig/specs/report/design.md"
cat > "$rig/.bulletfarm/profile.toml" <<'PROFILE'
schema = 1
languages = []
[surfaces]
all = ["**"]
[commands]
start = "sleep 60"
stop = "true"
[environment]
health = "true"
url = "http://127.0.0.1:{port}/"
PROFILE
git -C "$rig" add . && git -C "$rig" commit -qm "Finished feature"
head="$(git -C "$rig" rev-parse HEAD)"
"$BASH" "$T_ROOT/city/create.sh" --render-only --city "$city" --rig-name widget --rig-path "$rig" >/dev/null || exit 1
mkdir -p "$city/.gc/bulletfarm/profiles/widget" "$city/.gc/bulletfarm/receipts/widget-src"
ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$rig/.bulletfarm/profile.toml" > "$city/.gc/bulletfarm/profiles/widget/confirmed.sha256"
solo="$city/.gc/bulletfarm/receipts/widget-src/solo.json"
jq -n '{role:"solo",run_id:"widget-src",status:"done",acceptance:[{criterion:"Totals are reported."}]}' > "$solo"
source_row() {
  jq -n --arg head "$head" --arg solo "$solo" --arg flow "$1" '{"widget-src":{id:"widget-src",title:"Feature: report",issue_type:"convoy",status:"closed",
    metadata:{"bf.rig":"widget","bf.flow":$flow,"bf.phase":"draft","bf.published_head":$head,"bf.spec_dir":"specs/report",
      "bf.solo_receipt":$solo,"bf.design_sha256":"0000000000000000000000000000000000000000000000000000000000000000"}}}' > "$S/beads.json"
}
qa() {
  env -u GC_CITY -u GC_CITY_PATH -u GC_RIG -u GC_RIG_ROOT -u BULLETFARM_RIG_DIR GC_BIN="$S/bin/gc" BULLETFARM_WORKTREE_BASE="$base" \
    "$BASH" "$T_ROOT/bin/bulletfarm" --city "$city" --rig widget qa widget-src --json
}
created() { grep -c ' bd create ' "$S/gc.log" 2>/dev/null || true; }
trees() { git -C "$rig" worktree list --porcelain | grep -c '^worktree ' ; }

# The case from the field: the published design is not the accepted one.
source_row full
: > "$S/gc.log"
t_status 'a feature whose published design changed is refused' 1 qa
t_contains 'with the reason' 'published design differs from accepted design' "$T_OUT"
t_not_contains 'no run to retry or abort' 'did not start' "$T_OUT"
t_eq 'no QA run recorded' 0 "$(created)"
t_eq 'no worktree left behind' 1 "$(trees)"
t_eq 'nothing under the worktree base' '' "$(ls -A "$base")"

# A profile without a preview is refused before anything is recorded too.
git -C "$rig" checkout -q -b no-preview
printf 'schema = 1\nlanguages = []\n[surfaces]\nall = ["**"]\n[commands]\n' > "$rig/.bulletfarm/profile.toml"
git -C "$rig" commit -qam "No preview"
plain="$(git -C "$rig" rev-parse HEAD)"
ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$rig/.bulletfarm/profile.toml" > "$city/.gc/bulletfarm/profiles/widget/confirmed.sha256"
source_row direct
jq --arg head "$plain" '."widget-src".metadata["bf.published_head"]=$head' "$S/beads.json" > "$S/next" && mv -f "$S/next" "$S/beads.json"
: > "$S/gc.log"
t_status 'a profile without a preview is refused' 1 qa
t_contains 'naming the missing preview' 'needs an isolated preview' "$T_OUT"
t_eq 'still no QA run recorded' 0 "$(created)"
t_eq 'still no worktree' 1 "$(trees)"
git -C "$rig" checkout -q main
ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$rig/.bulletfarm/profile.toml" > "$city/.gc/bulletfarm/profiles/widget/confirmed.sha256"

# Checks pass, the run is recorded, then its checkout cannot be made: a branch
# of that name already exists. The run stays open and named; no checkout of it
# is left behind, and the unrelated branch is untouched.
source_row direct
git -C "$rig" branch bulletfarm/run-widget-qa1 "$plain"
: > "$S/gc.log"
t_status 'a failure after the QA run is recorded' 1 qa
t_eq 'one QA run recorded' 1 "$(created)"
t_contains 'names the run' 'qa: run widget-qa1 did not start.' "$T_OUT"
t_contains 'how to retry' 'Retry with bulletfarm qa widget-src' "$T_OUT"
t_contains 'how to abort' 'abort it with bulletfarm abort widget-qa1' "$T_OUT"
t_not_contains 'the run is not closed as blocked' ' bd close ' "$(cat "$S/gc.log")"
t_contains 'the failure is recorded on the run' 'bf.qa_message' "$(grep ' bd update widget-qa1 ' "$S/gc.log")"
t_eq 'no QA worktree' 1 "$(trees)"
t_eq 'the existing branch is untouched' "$plain" "$(git -C "$rig" rev-parse bulletfarm/run-widget-qa1)"

# A finished QA result of the same revision left open (here: blocked). Start
# does not answer with that old run as if QA had started. A start the checks
# refuse leaves it untouched; otherwise it is closed and a new run is
# recorded, and the answer names both.
jq -n --arg head "$head" '[{id:"widget-old",status:"open",created_at:"2026-12-01T10:00:00Z",
  metadata:{"bf.qa_source":"widget-src","bf.qa_head":$head,"bf.qa_state":"blocked"}}]' > "$S/qa-runs.json"
source_row full
: > "$S/gc.log"
t_status 'a refused start beside a blocked QA run' 1 qa
t_not_contains 'leaves the blocked run open' 'bd close widget-old' "$(cat "$S/gc.log")"
t_eq 'and records no new run' 0 "$(created)"
source_row direct
: > "$S/gc.log"
t_status 'a start beside a blocked QA run of the same revision' 1 qa
t_contains 'closes the blocked run' 'bd close widget-old' "$(cat "$S/gc.log")"
t_eq 'records a new run instead of returning the old one' 1 "$(created)"
t_contains 'the failure names the closed run' 'finished QA run widget-old was closed first' "$T_OUT"
t_contains 'and the new run' 'qa: run widget-qa1 did not start.' "$T_OUT"

# An older-format QA record (an unknown state, no tested revision) does not
# make the feature's QA reports unreadable: it reads as unknown, and the
# problem is named on that report alone.
jq -n --arg head "$head" '[
  {id:"widget-old",status:"closed",created_at:"2026-11-01T10:00:00Z",metadata:{"bf.qa_source":"widget-src","bf.qa_state":"passed"}},
  {id:"widget-new",status:"closed",created_at:"2026-12-01T10:00:00Z",metadata:{"bf.qa_source":"widget-src","bf.qa_head":$head,"bf.qa_state":"done",
    "bf.qa_report":({summary:"All criteria passed.",criteria:[]}|tojson)}}]' > "$S/qa-runs.json"
reports() {
  env -u GC_CITY -u GC_CITY_PATH -u GC_RIG -u GC_RIG_ROOT -u BULLETFARM_RIG_DIR GC_BIN="$S/bin/gc" BULLETFARM_WORKTREE_BASE="$base" \
    "$BASH" "$T_ROOT/bin/bulletfarm" --city "$city" --rig widget qa reports widget-src "$@"
}
report_field() { printf '%s' "$T_OUT" | jq -r --arg id "$1" ".reports[]|select(.qaRunId==\$id)|$2"; }
t_status 'reports read despite a malformed record' 0 reports --json
t_eq 'the malformed record reads as unknown' 'unknown' "$(report_field widget-old .state)"
t_contains 'naming its state' '"passed" (bf.qa_state)' "$(report_field widget-old .recordProblem)"
t_contains 'and the missing revision' 'no tested revision (bf.qa_head)' "$(report_field widget-old .recordProblem)"
t_eq 'the other report is intact' 'done/All criteria passed./null' "$(report_field widget-new '"\(.state)/\(.summary)/\(.recordProblem)"')"
t_status 'text reports read too' 0 reports
t_contains 'text names the record problem' 'The record of QA run widget-old is incomplete' "$T_OUT"
t_done
