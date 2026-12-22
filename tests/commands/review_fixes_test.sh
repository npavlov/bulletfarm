. "$(dirname "$0")/../helpers.sh"
t_scratch
. "$T_ROOT/tests/fixtures/pipeline/rework-setup.sh"
reset_source direct
export BF_FAKE_DIR="$T_SCRATCH/github" BF_FAKE_STATE="$T_SCRATCH/forge-calls" BF_FAKE_SCENARIO=discussions
mkdir -p "$BF_FAKE_STATE" "$T_SCRATCH/bin"
touch "$BF_FAKE_STATE/calls"
cp -R "$T_ROOT/tests/fixtures/forge/github" "$BF_FAKE_DIR"
ln -s "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "$T_SCRATCH/bin/gh"
export PATH="$T_SCRATCH/bin:$PATH"
sed -i.bak -e "s/3f1c2b7e9a0d4c5b6e7f8a9b0c1d2e3f4a5b6c7d/$sha/g" -e 's@feature/retry@bulletfarm/run-demo-run@g' "$BF_FAKE_DIR/pr-7.http"
# The change has a Code Review summary, and its review the record behind it. A
# later review of the same head found the summary there and posted none.
sed -i.bak "s/key=summary -->/key=summary-$sha -->/" "$BF_FAKE_DIR/issue-comments-marked.http"
jq --arg sha "$sha" '. + ([["rv-2","2026-01-02T00:00:00Z","true"],["rv-1","2026-01-01T00:00:00Z","true"],["rv-0","2025-12-31T00:00:00Z","false"]]
  | map({key: .[0], value: {id: .[0], status: "closed", issue_type: "task", created_at: .[1],
      metadata: {"bf.review_watch": "github/github.com/example-org/widgets", "bf.head_sha": $sha, "bf.change_number": 7, "bf.posted": .[2]}}}) | from_entries)' \
  "$BF_FIXTURE_DB" > "$T_SCRATCH/db" && mv -f "$T_SCRATCH/db" "$BF_FIXTURE_DB"
for review in rv-0 rv-1 rv-2; do
  mkdir -p "$city/.gc/bulletfarm/reviews/demo/$review"
  jq -n --arg sha "$sha" --arg review "$review" '{head_sha: $sha, findings: [
    {severity: "high", file: "src/a", path: "src/a", line: 2, side: "new", claim: "Posted inline.", key: "finding-1", listed: false},
    {severity: "medium", file: "src/b", path: "src/b", line: 5, side: "new", claim: "The limit is ignored.", impact: "Requests loop.",
     evidence: "Read by \($review).", suggested_fix: "Check the limit.", state: "new", listed: true}]}' > "$city/.gc/bulletfarm/reviews/demo/$review/report.json"
done
act() { "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo review-fixes demo-run --json "$@"; }
t_status 'list feedback on the published change' 0 act
listing="$T_OUT"; snapshot="$(jq -r .snapshot <<< "$listing")"
t_eq 'matched published revision' "$sha" "$(jq -r .headSha <<< "$T_OUT")"
t_status 'human and marked Code Review feedback available without marker text' 0 jq -e 'any(.comments[];.id=="github-inline:7007") and any(.comments[];.id|startswith("github-conversation:")) and all(.comments[];.body|contains("<!-- bulletfarm-review")|not)' <<< "$T_OUT"
t_eq 'a summary brings the findings it lists, in full, from its own review' 'The limit is ignored./Read by rv-1./Check the limit.' \
  "$(jq -r '.comments[] | select(.id == "github-conversation:7008") | .findings | map("\(.claim)/\(.evidence)/\(.suggested_fix)") | join("|")' <<< "$listing")"
t_eq 'no other comment does' 1 "$(jq '[.comments[] | select(.findings)] | length' <<< "$listing")"
t_status 'selection requires the revision and comment snapshot from listing' 1 act --comment github-inline:7007
t_status 'unknown comment cannot start work' 1 act --snapshot "$snapshot" --comment github-inline:9
cp -f "$BF_FAKE_DIR/human-thread.http" "$T_SCRATCH/original"
sed -i.bak 's/The retry count/The interval/' "$BF_FAKE_DIR/human-thread.http"
t_status 'edited feedback invalidates preview' 1 act --snapshot "$snapshot" --comment github-inline:7007
cp -f "$T_SCRATCH/original" "$BF_FAKE_DIR/human-thread.http"
t_eq 'source run still closed' closed "$(jq -r '."demo-run".status' "$BF_FIXTURE_DB")"
t_status 'apply exactly the selected comments' 0 act --snapshot "$snapshot" --comment github-inline:7007 --comment github-conversation:7008
t_eq 'rework uses same direct pipeline' implementing "$(jq -r '.phase' <<< "$T_OUT")"
file="$(ls "$city/.gc/bulletfarm/receipts/demo-run"/feedback-*.json)"
t_eq 'only selected feedback handed to worker' github-conversation:7008,github-inline:7007 "$(jq -r '[.comments[].id]|join(",")' "$file")"
t_eq 'a finding of the summary in full' 'Requests loop.' "$(jq -r '.comments[0].findings[0].impact' "$file")"
t_contains 'assigned note points to evidence' "$file" "$(jq -r '."demo-run".metadata["bf.rework_note"]' "$BF_FIXTURE_DB")"
t_contains 'and to the findings' 'there in full, under findings' "$(jq -r '."demo-run".metadata["bf.rework_note"]' "$BF_FIXTURE_DB")"
t_status 'same selection resumes same workflow' 0 act --snapshot "$snapshot" --comment github-inline:7007 --comment github-conversation:7008
sed -i.bak "s/$sha/0000000000000000000000000000000000000000/g" "$BF_FAKE_DIR/pr-7.http"
t_status 'foreign head cannot start a fix' 1 act --snapshot "$snapshot" --comment github-inline:7007
t_status 'feedback never wrote to forge' 1 grep -E ' (POST|PATCH|PUT|DELETE) ' "$BF_FAKE_STATE/calls"
ln -s "$T_ROOT/tests/fixtures/forge/fake-cli.sh" "$T_SCRATCH/bin/glab"
BF_FAKE_DIR="$T_ROOT/tests/fixtures/forge/gitlab" /bin/bash "$T_ROOT/lib/forge.sh" --forge gitlab --repo example-group/tools/widgets feedback 7 > "$T_SCRATCH/notes" || exit 1
t_eq 'GitLab includes Code Review notes and skips system events' gitlab-note:23,gitlab-note:24,gitlab-note:25 "$(jq -r 'map(.id)|join(",")' "$T_SCRATCH/notes")"
t_done
