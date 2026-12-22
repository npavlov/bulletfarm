# Contract: lib/forge.sh — one interface over GitHub and GitLab. The same
# suite runs against both implementations, replaying recorded responses
# through a fake `gh` / `glab` (tests/fixtures/forge/fake-cli.sh); no network.
# Both fixture sets describe the same invented repository, so most
# expectations are shared word for word.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/forge.sh"

t_scratch
S="$T_SCRATCH"
FX="$T_ROOT/tests/fixtures/forge"
mkdir -p "$S/bin"
ln -s "$FX/fake-cli.sh" "$S/bin/gh"
ln -s "$FX/fake-cli.sh" "$S/bin/glab"
PATH="$S/bin:$PATH"
export BF_FAKE_DIR BF_FAKE_STATE BF_FAKE_SCENARIO
unset BULLETFARM_FORGE BULLETFARM_FORGE_REPO BULLETFARM_FORGE_HOST

# Waiting is recorded, never done. The fixtures' rate-limit reset is
# 1796400000; "now" is five seconds before it, minus the one we add.
fake_sleep() { printf '%s\n' "$1" >> "$BF_FAKE_STATE/sleeps"; }
BF_FORGE_SLEEP=fake_sleep
BF_FORGE_NOW=$((1796400000 - 4))

SHA7=3f1c2b7e9a0d4c5b6e7f8a9b0c1d2e3f4a5b6c7d

# scenario [NAME] — fresh fake state; NAME selects @NAME routes.
scenario() {
  BF_FAKE_SCENARIO="${1:-}"
  BF_FAKE_STATE="$S/state"
  rm -rf "$BF_FAKE_STATE"
  mkdir -p "$BF_FAKE_STATE"
}

# op NAME WANT_EXIT COMMAND... — stdout in $OUT, stderr in $ERR.
op() {
  local name="$1" want="$2" got
  shift 2
  OUT="$("$@" 2> "$S/stderr")"
  got=$?
  ERR="$(cat "$S/stderr")"
  t_eq "$name: exit code${ERR:+ (stderr: $ERR)}" "$want" "$got"
}

# j [FLAGS] FILTER — jq over $OUT, compact and key-sorted.
j() { printf '%s' "$OUT" | jq -cS "$@" 2>&1; }

# writes — the calls that change something on the forge.
writes() { grep -E '^[0-9]+ (POST|PUT|PATCH|DELETE) ' "$BF_FAKE_STATE/calls" | grep -v ' graphql$' | cut -d' ' -f2-; }

# bodies METHOD ENDPOINT — request body files of matching calls, in order.
bodies() {
  awk -v m="$1" -v e="$2" '$2 == m && $3 == e { print $1 }' "$BF_FAKE_STATE/calls" \
    | while read -r n; do printf '%s\n' "$BF_FAKE_STATE/body.$n.json"; done
}
body_n() { bodies "$1" "$2" | sed -n "${3}p"; }

EXPECT_PRS='[
 {"number":7,"title":"Add retry to the fetch client","author":"alice-dev","labels":["enhancement"],
  "draft":false,"state":"open","source_branch":"feature/retry","target_branch":"main",
  "head_sha":"3f1c2b7e9a0d4c5b6e7f8a9b0c1d2e3f4a5b6c7d","updated_at":"2026-11-30T10:00:00Z","changed_lines":10},
 {"number":8,"title":"Rename config loader","author":"bob-dev","labels":[],
  "draft":true,"state":"open","source_branch":"chore/rename-loader","target_branch":"main",
  "head_sha":"8b2e4d6f0a1c3e5a7c9e1b3d5f7a9c1e3b5d7f9a","updated_at":"2026-11-29T16:30:00Z","changed_lines":2},
 {"number":9,"title":"Fix typo in README","author":"carol-dev","labels":["docs","small"],
  "draft":false,"state":"open","source_branch":"fix/readme-typo","target_branch":"develop",
  "head_sha":"c0ffee1234567890abcdef1234567890abcdef12","updated_at":"2026-11-28T08:15:00Z","changed_lines":2}]'
EXPECT_PRS="$(printf '%s' "$EXPECT_PRS" | jq -cS .)"

EXPECT_FILES="$(jq -cS . <<'EOF'
[{"path":"src/client/fetch.js","old_path":"src/client/fetch.js","status":"modified","additions":5,"deletions":2},
 {"path":"src/client/retry.js","old_path":"src/client/retry.js","status":"added","additions":3,"deletions":0},
 {"path":"docs/fetching.md","old_path":"docs/fetch.md","status":"renamed","additions":0,"deletions":0}]
EOF
)"

EXPECT_ISSUE="$(jq -cS . <<'EOF'
{"number":12,"title":"Export reports as CSV",
 "body":"Users want to download any report as a CSV file.\n\n- one row per line item\n- UTF-8 with a header row",
 "labels":["spec","reports"],"state":"open"}
EOF
)"

cat > "$S/review.json" <<'EOF'
{"summary": "Two findings need attention before merge.",
 "comments": [
  {"path": "src/client/fetch.js", "line": 15, "side": "new", "key": "f1", "body": "Retry count is hard-coded; take it from the options."},
  {"path": "src/client/fetch.js", "line": 11, "side": "new", "key": "f2", "body": "This import is now unused."},
  {"path": "src/client/fetch.js", "line": 14, "side": "old", "key": "f3", "body": "The old code returned the body even on errors."},
  {"path": "src/client/fetch.js", "line": 40, "side": "new", "key": "f4", "body": "Outside the diff: the timeout is never cleared."},
  {"path": "src/client/retry.js", "line": 2, "side": "new", "key": "f5", "body": "No delay between attempts."},
  {"path": "src/client/retry.js", "line": 3, "side": "new", "key": "f6", "body": "The forge refuses this position."}
 ]}
EOF
printf 'Retry is hard-coded.\n' > "$S/one.md"
printf 'Adds a section on retries.\n\nSpec: docs/specs/retry.md\n' > "$S/pr-body.md"

contract() {
  local forge="$1" repo="$2" F E
  F="[$forge]"
  BF_FAKE_DIR="$FX/$forge"
  bf_forge_use "$forge" "$repo"
  if [ "$forge" = github ]; then E="repos/$repo"; else E="projects/$(jq -rn --arg r "$repo" '$r | @uri')"; fi

  # ---- list open PRs/MRs: two pages, one shape.
  scenario
  op "$F list" 0 bf_forge_list_prs
  t_eq "$F list: shape and values" "$EXPECT_PRS" "$(j 'map(del(.url))')"
  t_contains "$F list: urls point at the forge" "/7" "$(j '.[0].url')"
  if [ "$forge" = github ]; then
    t_eq "$F list: two GraphQL pages" "2" "$(grep -c ' POST graphql$' "$BF_FAKE_STATE/calls")"
    t_eq "$F list: second page asks for the cursor" '"Y3Vyc29yOnYyOjI="' \
      "$(jq -c '.variables.cursor' "$(body_n POST graphql 2)")"
  else
    t_eq "$F list: two pages of merge requests" "2" "$(grep -c '/merge_requests?state=opened' "$BF_FAKE_STATE/calls")"
    t_eq "$F list: diffs read for line counts" "3" "$(grep -c '/diffs?' "$BF_FAKE_STATE/calls")"
  fi

  # ---- one PR/MR; a missing one.
  scenario
  op "$F get_pr" 0 bf_forge_get_pr 7
  t_eq "$F get_pr: same shape as the list" "$(printf '%s' "$EXPECT_PRS" | jq -cS '.[0]')" "$(j 'del(.url)')"
  scenario
  op "$F get_pr missing" 3 bf_forge_get_pr 404
  t_eq "$F get_pr missing: error kind" '"not_found"' "$(j '.error.kind')"
  t_eq "$F get_pr missing: http status" '404' "$(j '.error.http_status')"
  op "$F get_pr bad number" 2 bf_forge_get_pr seven
  t_eq "$F get_pr bad number: usage" '"usage"' "$(j '.error.kind')"

  # ---- changed paths and the diff.
  scenario
  op "$F changed_paths" 0 bf_forge_changed_paths 7
  t_eq "$F changed_paths: shape and values" "$EXPECT_FILES" "$(j .)"
  scenario
  op "$F changed_paths missing" 3 bf_forge_changed_paths 404

  scenario diff
  op "$F diff" 0 bf_forge_diff 7
  t_eq "$F diff: number" "7" "$(j .number)"
  t_contains "$F diff: file header" "--- a/src/client/fetch.js" "$(j -r .diff)"
  t_contains "$F diff: new file" "+++ b/src/client/retry.js" "$(j -r .diff)"
  t_contains "$F diff: hunk" "@@ -10,6 +10,9 @@" "$(j -r .diff)"
  t_contains "$F diff: added line" "+  if (!res.ok) {" "$(j -r .diff)"
  scenario diff
  op "$F diff --raw" 0 bf_forge_diff 7 --raw
  t_eq "$F diff --raw: plain text" "diff --git a/" "$(printf '%s' "$OUT" | head -n 1 | cut -c1-13)"
  if [ "$forge" = github ]; then
    scenario diff_too_large
    op "$F diff too large: assembled from files" 0 bf_forge_diff 7
    t_contains "$F diff too large: has the new file" "+++ b/src/client/retry.js" "$(j -r .diff)"
    t_contains "$F diff too large: has the hunk" "+  return res.json();" "$(j -r .diff)"
  fi

  # ---- review: inline comments + summary, then an idempotent rerun.
  scenario
  op "$F post_review" 0 bf_forge_post_review 7 "$S/review.json"
  t_eq "$F post_review: counts" '{"failed":0,"fallback":2,"posted":5,"skipped":0}' "$(j .counts)"
  t_eq "$F post_review: statuses in order" '["posted","posted","posted","fallback","posted","fallback"]' \
    "$(j '[.comments[].status]')"
  t_eq "$F post_review: keys kept" '["f1","f2","f3","f4","f5","f6"]' "$(j '[.comments[].key]')"
  t_eq "$F post_review: summary posted" '{"key":"summary","status":"posted"}' "$(j '.summary | {key, status}')"
  t_eq "$F post_review: head sha" "\"$SHA7\"" "$(j .head_sha)"
  t_eq "$F post_review: inline result shape" '{"line":15,"path":"src/client/fetch.js","side":"new"}' \
    "$(j '.comments[0] | {path, line, side}')"
  if [ "$forge" = github ]; then
    t_eq "$F inline: added line, RIGHT, pinned to head" \
      "{\"commit_id\":\"$SHA7\",\"line\":15,\"path\":\"src/client/fetch.js\",\"side\":\"RIGHT\"}" \
      "$(jq -cS '{path, line, side, commit_id}' "$(body_n POST "$E/pulls/7/comments" 1)")"
    t_eq "$F inline: context line" '{"line":11,"side":"RIGHT"}' \
      "$(jq -cS '{line, side}' "$(body_n POST "$E/pulls/7/comments" 2)")"
    t_eq "$F inline: removed line on the LEFT" '{"line":14,"side":"LEFT"}' \
      "$(jq -cS '{line, side}' "$(body_n POST "$E/pulls/7/comments" 3)")"
    notes="$E/issues/7/comments"
    inline="$E/pulls/7/comments"
  else
    t_eq "$F inline: added line has new_line only" \
      '{"base_sha":"1111111111111111111111111111111111111111","head_sha":"3f1c2b7e9a0d4c5b6e7f8a9b0c1d2e3f4a5b6c7d","new_line":15,"new_path":"src/client/fetch.js","old_path":"src/client/fetch.js","position_type":"text","start_sha":"2222222222222222222222222222222222222222"}' \
      "$(jq -cS '.position' "$(body_n POST "$E/merge_requests/7/discussions" 1)")"
    t_eq "$F inline: context line has both lines" '{"new_line":11,"old_line":11}' \
      "$(jq -cS '.position | {old_line, new_line}' "$(body_n POST "$E/merge_requests/7/discussions" 2)")"
    t_eq "$F inline: removed line has old_line only" '{"new_line":null,"old_line":14}' \
      "$(jq -cS '.position | {old_line, new_line}' "$(body_n POST "$E/merge_requests/7/discussions" 3)")"
    notes="$E/merge_requests/7/notes"
    inline="$E/merge_requests/7/discussions"
  fi
  t_eq "$F inline: five positioned attempts" "5" "$(bodies POST "$inline" | wc -l | tr -d ' ')"
  t_eq "$F fallbacks and summary as plain comments" "3" "$(bodies POST "$notes" | wc -l | tr -d ' ')"
  t_eq "$F fallback outside the diff names file:line" '`src/client/fetch.js:40`' \
    "$(jq -r '.body' "$(body_n POST "$notes" 1)" | head -n 1)"
  t_eq "$F fallback after a refused position" '`src/client/retry.js:3`' \
    "$(jq -r '.body' "$(body_n POST "$notes" 2)" | head -n 1)"
  t_eq "$F body carries the marker last" '<!-- bulletfarm-review key=f1 -->' \
    "$(jq -r '.body' "$(body_n POST "$inline" 1)" | tail -n 1)"
  t_eq "$F summary marker" '<!-- bulletfarm-review key=summary -->' \
    "$(jq -r '.body' "$(body_n POST "$notes" 3)" | tail -n 1)"

  # The rerun finds every marker (across two pages) and writes nothing.
  op "$F post_review rerun" 0 bf_forge_post_review 7 "$S/review.json"
  t_eq "$F rerun: all skipped" '{"failed":0,"fallback":0,"posted":0,"skipped":7}' "$(j .counts)"
  t_eq "$F rerun: no new writes" "8" "$(writes | wc -l | tr -d ' ')"

  # Single-comment helpers; a comment without a key gets a stable one.
  scenario
  op "$F post_inline" 0 bf_forge_post_inline 7 src/client/fetch.js 15 new "$S/one.md"
  t_eq "$F post_inline: posted" '"posted"' "$(j '.comments[0].status')"
  key="$(j -r '.comments[0].key')"
  t_eq "$F post_inline: derived key" "yes" "$(printf '%s' "$key" | grep -Eq '^[0-9a-f]{16}$' && echo yes)"
  op "$F post_inline again: same key" 0 bf_forge_post_inline 7 src/client/fetch.js 15 new "$S/one.md"
  t_eq "$F post_inline: key is stable" "\"$key\"" "$(j '.comments[0].key')"
  scenario
  op "$F post_summary" 0 bf_forge_post_summary 7 "$S/one.md" run-42
  t_eq "$F post_summary" '{"key":"run-42","kind":"summary","status":"posted"}' "$(j '.summary | {key, kind, status}')"
  op "$F post_inline bad side" 2 bf_forge_post_inline 7 src/client/fetch.js 15 middle "$S/one.md"
  t_eq "$F post_inline bad side: failed" '"failed"' "$(j '.comments[0].status')"
  op "$F post_review bad file" 2 bf_forge_post_review 7 "$S/absent.json"

  # ---- our own review threads. A push outdates a thread on both forges; only
  # GitLab can also resolve it. A later copy of a marker does not count.
  scenario threads
  op "$F review_threads" 0 bf_forge_review_threads 7
  t_eq "$F review_threads: the head they belong to" "{\"head_sha\":\"$SHA7\",\"number\":7}" "$(j '{number, head_sha}')"
  t_eq "$F review_threads: an outdated thread stays open" '[true,false,null]' \
    "$(j '.threads[] | select(.key == "finding-open") | [.outdated, .resolved, .resolved_by]')"
  t_eq "$F review_threads: one a person resolved" '[true,"person"]' \
    "$(j '.threads[] | select(.key == "finding-closed") | [.resolved, .resolved_by]')"
  op "$F review_threads bad number" 2 bf_forge_review_threads x
  if [ "$forge" = github ]; then
    t_eq "$F review_threads: only ours, over two pages" '["PRRT_closed","PRRT_open"]' "$(j '[.threads[].thread]')"
    op "$F reopen_thread: nothing to open again" 2 bf_forge_reopen_thread 7 PRRT_closed
  else
    t_eq "$F review_threads: only ours" '["c105ed","4a11bac","a0pen","9a5ed"]' "$(j '[.threads[].thread]')"
    t_eq "$F review_threads: one a push resolved" '[true,"push"]' \
      "$(j '.threads[] | select(.key == "finding-pushed") | [.resolved, .resolved_by]')"
    t_eq "$F review_threads: a plain note cannot be resolved" '[false,null]' \
      "$(j '.threads[] | select(.key == "finding-note") | [.resolved, .resolved_by]')"
    op "$F reopen_thread" 0 bf_forge_reopen_thread 7 9a5ed
    t_eq "$F reopen_thread: request" '{"resolved":false}' "$(jq -cS . "$(body_n PUT "$E/merge_requests/7/discussions/9a5ed" 1)")"
    op "$F reopen_thread: a thread ID is no path" 2 bf_forge_reopen_thread 7 ../notes/1
  fi

  # ---- issues: rate limit with reset, rate limit too long, a 5xx, missing.
  scenario
  op "$F read_issue after a rate limit" 0 bf_forge_read_issue 12
  t_eq "$F read_issue: shape and values" "$EXPECT_ISSUE" "$(j 'del(.url)')"
  t_eq "$F read_issue: waited as told" "5" "$(cat "$BF_FAKE_STATE/sleeps")"
  t_contains "$F read_issue: says it waits" "waiting 5s" "$ERR"
  scenario
  op "$F rate limit beyond the wait cap" 5 bf_forge_read_issue 13
  t_eq "$F rate limited: kind" '"rate_limited"' "$(j .error.kind)"
  t_eq "$F rate limited: did not sleep for an hour" "no" "$([ -f "$BF_FAKE_STATE/sleeps" ] && echo yes || echo no)"
  scenario
  op "$F 502 is retried" 0 bf_forge_read_issue 14
  t_eq "$F 502: backoff" "2" "$(cat "$BF_FAKE_STATE/sleeps")"
  scenario
  BF_FORGE_RETRIES=0 op "$F 502 with no retries left" 1 bf_forge_read_issue 14
  scenario
  op "$F read_issue missing" 3 bf_forge_read_issue 404

  # ---- labels.
  scenario label_add
  op "$F add_label creates a missing label" 0 bf_forge_add_label 7 "needs review"
  t_eq "$F add_label: labels after" '{"labels":["enhancement","needs review"],"number":7}' "$(j .)"
  t_eq "$F add_label: label created" '"needs review"' "$(jq -c .name "$(body_n POST "$E/labels" 1)")"
  scenario label_remove
  op "$F remove_label" 0 bf_forge_remove_label 7 enhancement
  t_eq "$F remove_label: labels after" '{"labels":[],"number":7}' "$(j .)"
  scenario label_absent
  op "$F remove_label not present" 0 bf_forge_remove_label 7 absent
  t_eq "$F remove_label not present: unchanged" '{"labels":["enhancement"],"number":7}' "$(j .)"
  op "$F add_label with a comma" 2 bf_forge_add_label 7 "a,b"

  # ---- draft PR/MR.
  scenario
  op "$F open_draft" 0 bf_forge_open_draft feature/retry-docs "Document retry behaviour" "$S/pr-body.md"
  t_eq "$F open_draft: result" '{"existing":false,"number":10}' "$(j 'del(.url)')"
  t_contains "$F open_draft: url" "/10" "$(j -r .url)"
  if [ "$forge" = github ]; then
    t_eq "$F open_draft: request" \
      '{"base":"main","draft":true,"head":"feature/retry-docs","title":"Document retry behaviour"}' \
      "$(jq -cS '{base, draft, head, title}' "$(body_n POST "$E/pulls" 1)")"
    t_eq "$F open_draft: body sent" "Spec: docs/specs/retry.md" "$(jq -r .body "$(body_n POST "$E/pulls" 1)" | grep -v '^$' | tail -n 1)"
  else
    t_eq "$F open_draft: request" \
      '{"source_branch":"feature/retry-docs","target_branch":"main","title":"Draft: Document retry behaviour"}' \
      "$(jq -cS '{source_branch, target_branch, title}' "$(body_n POST "$E/merge_requests" 1)")"
    t_eq "$F open_draft: body sent" "Spec: docs/specs/retry.md" "$(jq -r .description "$(body_n POST "$E/merge_requests" 1)" | grep -v '^$' | tail -n 1)"
  fi
  scenario draft_exists
  op "$F open_draft when one exists" 0 bf_forge_open_draft feature/retry "Add retry" "$S/pr-body.md" main
  t_eq "$F open_draft existing" '{"existing":true,"number":7}' "$(j 'del(.url)')"
  op "$F find_change" 0 bf_forge_find_change feature/retry
  t_eq "$F find_change: the open change of the branch" "[7,\"open\",\"feature/retry\",\"$SHA7\",null]" "$(j '[.number, .state, .source_branch, .head_sha, .changed_lines]')"
  t_contains "$F find_change: url" "/7" "$(j -r .url)"
  op "$F find_change without one" 0 bf_forge_find_change feature/none
  t_eq "$F find_change: null" null "$(j .)"

  # ---- the description: read whole, replaced whole, nothing else sent.
  scenario
  op "$F read_body" 0 bf_forge_read_body 7
  t_eq "$F read_body: shape and values" '{"body":"See the linked issue.","draft":false,"number":7,"state":"open"}' "$(j .)"
  scenario no_body
  op "$F read_body without a description" 0 bf_forge_read_body 7
  t_eq "$F read_body without a description: empty text" '""' "$(j .body)"
  scenario merged
  op "$F read_body merged" 0 bf_forge_read_body 7
  t_eq "$F read_body merged: state" '"merged"' "$(j .state)"
  scenario body_missing
  op "$F read_body: a response with no description field is an error" 1 bf_forge_read_body 7
  scenario
  op "$F read_body missing" 3 bf_forge_read_body 404
  op "$F read_body bad number" 2 bf_forge_read_body seven
  printf 'Kept \r\nbytes: `code` "quoted" \\ tab\there — é\n\nno newline at the end' > "$S/new-body.md"
  op "$F update_body" 0 bf_forge_update_body 7 "$S/new-body.md"
  t_eq "$F update_body: result" '{"number":7}' "$(j 'del(.url)')"
  if [ "$forge" = github ]; then sent="$(body_n PATCH "$E/pulls/7" 1)"; text=body; else sent="$(body_n PUT "$E/merge_requests/7" 1)"; text=description; fi
  t_eq "$F update_body: sends only the description" "[\"$text\"]" "$(jq -c keys "$sent")"
  jq -j ".$text" "$sent" > "$S/sent-body"
  t_status "$F update_body: byte for byte" 0 cmp "$S/new-body.md" "$S/sent-body"
  op "$F update_body without a file" 2 bf_forge_update_body 7 "$S/absent.md"

  # ---- check results of one exact revision: one shape, every state apart.
  local state want
  scenario checks_failed
  op "$F checks" 0 bf_forge_checks 7 "$SHA7"
  t_eq "$F checks: bound to the revision asked for" "\"$SHA7\"" "$(j .head_sha)"
  t_eq "$F checks: one failed" '"failed"' "$(j .state)"
  t_eq "$F checks: the failed check, from any page, comes first" \
    '{"may_fail":false,"name":"lint","required":true,"state":"failed"}' "$(j '.checks[0] | {name, state, required, may_fail}')"
  t_eq "$F checks: skipped is not passed" '"skipped"' "$(j '.checks[] | select(.name == "docs") | .state')"
  t_contains "$F checks: a link to the forge" "9002" "$(j -r '.checks[0].url')"
  t_eq "$F checks: text is one line" "0" "$(j '[.checks[] | .name, .detail | select(test("\\n"))] | length')"
  if [ "$forge" = github ]; then
    t_eq "$F checks: runs and statuses; a superseded run does not count" \
      '{"failed":1,"passed":2,"running":0,"skipped":1,"unknown":0}' "$(j .counts)"
    t_eq "$F checks: second page asks for the cursor" yes \
      "$(jq -r 'if (.query | contains("after: \"Y2hlY2tzOjI=\"")) then "yes" else "no" end' "$(body_n POST graphql 2)")"
    t_eq "$F checks: not required is said" 'false' "$(j '.checks[] | select(.name == "coverage") | .required')"
    scenario checks_expected
    op "$F checks, a required one never reported" 0 bf_forge_checks 7 "$SHA7"
    t_eq "$F checks, a required one never reported: not passed" '"running"' "$(j .state)"
    scenario checks_no_commit
    op "$F checks of an unknown revision" 3 bf_forge_checks 7 "$SHA7"
  else
    t_eq "$F checks: the merge request pipeline, not a newer branch or other revision's" \
      '{"failed":2,"passed":1,"running":0,"skipped":1,"unknown":0}' "$(j .counts)"
    t_eq "$F checks: allowed to fail is not required" '{"may_fail":true,"required":false}' \
      "$(j '.checks[] | select(.name == "audit") | {may_fail, required}')"
    scenario checks_merged
    op "$F checks of a merged-results pipeline" 0 bf_forge_checks 7 "$SHA7"
    t_eq "$F checks of a merged-results pipeline: bound by its parent" '"passed"' "$(j .state)"
    scenario checks_invalid
    op "$F checks of a pipeline without jobs" 0 bf_forge_checks 7 "$SHA7"
    t_eq "$F checks of a pipeline without jobs: the pipeline failed" '["failed","gitlab-pipeline:501"]' "$(j '[.state, .checks[0].id]')"
  fi
  for state in passed running unknown skipped; do
    scenario "checks_$state"
    op "$F checks $state" 0 bf_forge_checks 7 "$SHA7"
    t_eq "$F checks $state: state" "\"$state\"" "$(j .state)"
  done
  scenario checks_none
  op "$F checks, none reported" 0 bf_forge_checks 7 "$SHA7"
  t_eq "$F checks, none reported: its own state" '["none",0]' "$(j '[.state, (.checks | length)]')"
  scenario checks_forbidden
  op "$F checks without permission" 4 bf_forge_checks 7 "$SHA7"
  t_eq "$F checks without permission: no state at all" '["auth",null]' "$(j '[.error.kind, .state]')"
  scenario checks_limited
  op "$F checks rate limited" 5 bf_forge_checks 7 "$SHA7"
  op "$F checks of a short SHA" 2 bf_forge_checks 7 3f1c2b7

  # ---- many changes, one request.
  scenario checks_many
  op "$F checks_many" 0 bf_forge_checks_many "7:$SHA7" 8:8b2e4d6f0a1c3e5a7c9e1b3d5f7a9c1e3b5d7f9a 9:c0ffee1234567890abcdef1234567890abcdef12
  t_eq "$F checks_many: one state each; a revision the forge does not answer for is unknown" \
    '[[7,"failed"],[8,"passed"],[9,"unknown"]]' "$(j '[.[] | [.number, .state]]')"
  t_eq "$F checks_many: one request" "1" "$(wc -l < "$BF_FAKE_STATE/calls" | tr -d ' ')"
  op "$F checks_many without a revision" 2 bf_forge_checks_many 7

  # ---- the end of a failed check's log.
  if [ "$forge" = github ]; then prefix=github-check; else prefix=gitlab-job; fi
  scenario
  op "$F check_excerpt" 0 bf_forge_check_excerpt "$prefix:9002"
  t_contains "$F check_excerpt: the failure" 'storage.go:147: unchecked conversion
export REGISTRY_TOKEN=[redacted]
make: *** [lint] Error 1' "$(j -r .excerpt)"
  t_not_contains "$F check_excerpt: no credential" 'example-not-a-real-value' "$OUT"
  t_not_contains "$F check_excerpt: no cleanup" 'cleanup' "$OUT"
  op "$F check_excerpt without a log" 0 bf_forge_check_excerpt "$prefix:9009"
  t_contains "$F check_excerpt without a log: says why" 'could not be read' "$(j -r .unavailable)"
  op "$F check_excerpt of no check" 2 bf_forge_check_excerpt 9002
  if [ "$forge" = github ]; then
    op "$F check_excerpt of another app" 0 bf_forge_check_excerpt github-check:9003
    t_contains "$F check_excerpt of another app: its own text" 'guide.md links to a missing page' "$(j -r .excerpt)"
  fi

  # ---- authentication.
  scenario auth
  op "$F 401" 4 bf_forge_list_prs
  t_eq "$F 401: kind" '"auth"' "$(j .error.kind)"
  scenario nologin
  op "$F CLI not logged in" 4 bf_forge_list_prs

  # ---- run as a command.
  scenario
  op "$F as a command" 0 /bin/bash "$T_ROOT/lib/forge.sh" --forge "$forge" --repo "$repo" get-pr 7
  t_eq "$F as a command: number" "7" "$(j .number)"
}

contract github example-org/widgets
contract gitlab example-group/tools/widgets

# ---- configuration errors, forge-independent.
scenario
bf_forge_use "" ""
op "no forge" 2 bf_forge_list_prs
t_contains "no forge: says what to set" "BULLETFARM_FORGE" "$(j -r .error.message)"
bf_forge_use bitbucket a/b
op "unknown forge" 2 bf_forge_list_prs
bf_forge_use github a/b/c
op "GitHub repo with a subgroup" 2 bf_forge_list_prs
bf_forge_use gitlab noslash
op "repo without a namespace" 2 bf_forge_list_prs
bf_forge_use github example-org/widgets
# A PATH with the basic tools and jq, but no gh.
mkdir -p "$S/nogh"
for tool in jq dirname mktemp rm cat; do ln -s "$(command -v "$tool")" "$S/nogh/$tool"; done
op "gh missing" 2 /usr/bin/env PATH="$S/nogh" /bin/bash -c ". '$T_ROOT/lib/forge.sh'; bf_forge_list_prs"
t_contains "gh missing: names the CLI" "gh not found" "$ERR"
op "unknown operation" 2 /bin/bash "$T_ROOT/lib/forge.sh" frobnicate

t_done
