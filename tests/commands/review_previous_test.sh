# Contract: a review after an earlier one gets that review's confirmed findings
# and the diff since its head, unless the target branch or a rebase makes the
# whole change the thing to review. Real Git repositories; only the forge's
# answers (changed paths, diff, head) and the bead store are fakes.
. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"; reviews="$city/.gc/bulletfarm/reviews/demo"
trap 'chmod -R u+w "$city" 2>/dev/null; t_cleanup' EXIT
mkdir -p "$reviews" "$T_SCRATCH/pack/lib" "$T_SCRATCH/pack/commands" "$T_SCRATCH/bin"
export GIT_CONFIG_GLOBAL="$T_SCRATCH/gitconfig" GIT_CONFIG_NOSYSTEM=1
remote="$T_SCRATCH/upstream"; git init -q "$remote"
# This forge shows text whatever the change's attributes say.
echo '* !diff' > "$remote/.git/info/attributes"
git config --file "$GIT_CONFIG_GLOBAL" "url.file://$remote.insteadOf" https://gitlab.com/example-group/tools/widgets.git
git config --file "$GIT_CONFIG_GLOBAL" user.name Fixture
git config --file "$GIT_CONFIG_GLOBAL" user.email fixture@example.invalid
# The pack with a forge that answers from the repository. FORGE_PATCH selects
# the two shapes lib/forge.sh returns: Git's own diff, or one assembled from
# hunks without the header lines for new, deleted and renamed files.
ln -s "$T_ROOT/commands/review-sweep" "$T_SCRATCH/pack/commands/review-sweep"
cat > "$T_SCRATCH/pack/lib/forge.sh" <<'FAKE'
while [ $# -gt 0 ]; do case "$1" in --forge|--repo|--host) shift 2 ;; *) break ;; esac; done
head="$(git -C "$FORGE_REMOTE" rev-parse refs/merge-requests/7/head)"
base="$(git -C "$FORGE_REMOTE" merge-base main "$head")"
case "$1" in
  get-pr) jq -n --arg sha "$head" '{head_sha: $sha, target_branch: "main"}' ;;
  changed-paths) git -C "$FORGE_REMOTE" diff --name-status -M "$base" "$head" |
    jq -Rn '[inputs | split("\t") | {path: .[-1], old_path: .[1]}]' ;;
  diff) git -C "$FORGE_REMOTE" diff -M "$base" "$head" |
    if [ "${FORGE_PATCH:-}" = assembled ]; then
      grep -Ev '^(index |new file mode |deleted file mode |old mode |new mode |similarity index |rename from |rename to )'
    else cat; fi ;;
  *) exit 1 ;;
esac
FAKE
export FORGE_REMOTE="$remote" GC_BIN="$T_SCRATCH/bin/gc" STORE="$T_SCRATCH/store"
mkdir -p "$STORE"
cat > "$GC_BIN" <<'FAKE'
#!/bin/sh
for arg; do [ -f "$STORE/$arg" ] && exec cat "$STORE/$arg"; done
exit 1
FAKE
chmod +x "$GC_BIN"
r() { git -C "$remote" "$@"; }
commit() { r add -A && r commit -qm "$1"; }
propose() { r update-ref refs/merge-requests/7/head proposal; }
head_of() { r rev-parse refs/merge-requests/7/head; }
# review ID [PREVIOUS_ID] [EXTRA_METADATA]: prepares the inputs of one review.
review() {
  local id="$1" previous="${2:-}" extra="${3:-}" handoff="" prior=""
  [ -n "$extra" ] || extra='{}'
  mkdir -p "$reviews/$id"
  if [ -n "$previous" ]; then
    prior="$(jq -r .head_sha "$reviews/$previous/handoff.json")"
    handoff="$(ruby -rjson -rdigest -e 'puts Digest::SHA256.hexdigest(JSON.generate(JSON.parse(File.binread(ARGV[0]))))' "$reviews/$previous/handoff.json")"
  fi
  jq -n --arg id "$id" --arg sha "$(head_of)" --arg previous "$previous" --arg prior "$prior" --arg handoff "$handoff" --argjson extra "$extra" \
    '[{id: $id, metadata: ({"bf.head_sha": $sha, "bf.forge": "gitlab", "bf.host": "gitlab.com", "bf.repository": "example-group/tools/widgets", "bf.change_number": 7}
      + (if $previous == "" then {} else {"bf.previous_review": $previous, "bf.previous_head": $prior, "bf.previous_handoff": $handoff} end) + $extra)}]' > "$STORE/$id"
  "$T_SCRATCH/pack/commands/review-sweep/checkout.sh" "$city" demo "$id" "$reviews/$id" || return
  jq -n --arg id "$id" --arg sha "$(head_of)" \
    '{receipt: "bulletfarm/review-handoff/v1", review_id: $id, head_sha: $sha, findings: [{file: "src/pay.txt", line: 3, side: "new", claim: "The amount is not checked."}]}' > "$reviews/$id/handoff.json"
  jq '{head_sha, comments: [], findings: [.findings[0] + {path: "src/pay.txt", key: "finding-pay"}]}' "$reviews/$id/handoff.json" > "$reviews/$id/report.json"
}
# Which thread the earlier finding has, and where its line is now.
followed() { jq -r '.[0] | "\(.key) \(.at // {} | "\(.file):\(.line)")"' "$reviews/$1/inputs/followed.json"; }
scope() { jq -r '[.scope, .reason // empty] | join(": ")' "$reviews/$1/inputs/scope.json"; }
delta() { cat "$reviews/$1/inputs/previous/changes.patch"; }
delta_paths() { jq -r 'map(.path) | sort | join(" ")' "$reviews/$1/inputs/previous/changes.json"; }

mkdir -p "$remote/src" "$remote/docs"
seq 1 20 > "$remote/src/shared.txt"; echo keep > "$remote/src/old-name.txt"; seq 1 9 >> "$remote/src/old-name.txt"
echo gone > "$remote/src/removed.txt"; echo guide > "$remote/docs/guide.txt"
commit Start; r branch -M main
r checkout -q -b proposal
printf 'pay\ntotal\nsend\n' > "$remote/src/pay.txt"
sed -i.bak 's/^2$/two/' "$remote/src/shared.txt"; rm -f "$remote/src/shared.txt.bak" "$remote/src/removed.txt"
r mv src/old-name.txt src/new-name.txt; echo more >> "$remote/src/new-name.txt"
commit Propose; propose
start="$(r rev-parse proposal)"

for shape in git assembled; do
  export FORGE_PATCH="$shape"
  r checkout -q -B proposal "$start"; r branch -f main "$start~1"; propose
  p="$shape-"
  t_status "$shape: a first review" 0 review "${p}one"
  t_eq "$shape: covers the whole change" full "$(scope "${p}one")"
  t_status "$shape: and has no earlier findings" 1 test -e "$reviews/${p}one/inputs/previous"
  t_status "$shape: nor threads to follow" 1 test -e "$reviews/${p}one/inputs/followed.json"

  # New commits on the same base. The change marks its own file as binary.
  printf 'pay\ncheck\ntotal\nsend\n' > "$remote/src/pay.txt"
  echo '*.txt -diff' > "$remote/.gitattributes"
  commit Fix; propose
  t_status "$shape: a review of new commits" 0 review "${p}two" "${p}one"
  t_eq "$shape: covers the changes" changes "$(scope "${p}two")"
  t_eq "$shape: names the earlier review and head" "${p}one $start" "$(jq -r '"\(.previous_review) \(.previous_head)"' "$reviews/${p}two/inputs/scope.json")"
  t_eq "$shape: only what changed since is in scope" '.gitattributes src/pay.txt' "$(delta_paths "${p}two")"
  t_contains "$shape: an attribute in the change cannot hide its lines" '+check' "$(delta "${p}two")"
  t_eq "$shape: the earlier findings come along" 'The amount is not checked.' "$(jq -r '.[0].claim' "$reviews/${p}two/inputs/previous/findings.json")"
  t_eq "$shape: with their thread and the line they are on now" 'finding-pay src/pay.txt:4' "$(followed "${p}two")"
  t_contains "$shape: the whole diff stays for context and anchors" '+two' "$(cat "$reviews/${p}two/inputs/diff.patch")"
  t_eq "$shape: the inputs are read-only" '' "$(find "$reviews/${p}two/inputs/previous" "$reviews/${p}two/inputs/scope.json" -perm -0200 | head -1)"

  # The operator asks for all of it.
  t_status "$shape: a full review on request" 0 review "${p}asked" "${p}one" '{"bf.review_full":"true"}'
  t_eq "$shape: says who asked" 'full: the operator asked for a full review' "$(scope "${p}asked")"
  t_status "$shape: it decides on no earlier finding" 1 test -e "$reviews/${p}asked/inputs/previous"
  t_eq "$shape: but the gate knows their threads" 'finding-pay src/pay.txt:4' "$(followed "${p}asked")"

  # The target moves in other files and is merged into the branch.
  second="$(r rev-parse proposal)"
  r checkout -q main; echo news >> "$remote/docs/guide.txt"; commit 'Other work'
  r checkout -q proposal; r merge -q --no-edit main >/dev/null; echo last >> "$remote/src/pay.txt"; commit 'After the merge'; propose
  t_status "$shape: a review after merging the target" 0 review "${p}merged" "${p}two"
  t_eq "$shape: still covers the changes" changes "$(scope "${p}merged")"
  t_eq "$shape: without the target's own" src/pay.txt "$(delta_paths "${p}merged")"

  # The same work rebased instead.
  r checkout -q -B proposal "$second"; r rebase -q main; propose
  t_status "$shape: a rebase with the same diff" 0 review "${p}rebased" "${p}two"
  t_eq "$shape: rechecks the earlier findings only" 'changes 0' "$(scope "${p}rebased") $(delta "${p}rebased" | wc -c | tr -d ' ')"
  echo last >> "$remote/src/pay.txt"; commit 'After the rebase'; propose
  t_status "$shape: a rebase that changes the diff" 0 review "${p}changed" "${p}two"
  t_eq "$shape: is reviewed in full" 'full: the branch was rebased and its diff changed' "$(scope "${p}changed")"

  # The target moves inside a file of the change.
  r checkout -q main; sed -i.bak 's/^19$/nineteen/' "$remote/src/shared.txt"; rm -f "$remote/src/shared.txt.bak"; commit 'Same file'
  r checkout -q -B proposal "$second"; r merge -q --no-edit main >/dev/null; propose
  t_status "$shape: a review after the target changed the same file" 0 review "${p}shared" "${p}two"
  t_eq "$shape: is reviewed in full" 'full: the target branch changed files of this change: src/shared.txt' "$(scope "${p}shared")"
  t_status "$shape: and gets no earlier findings" 1 test -e "$reviews/${p}shared/inputs/previous"
  t_eq "$shape: the gate knows their threads" 'finding-pay src/pay.txt:3' "$(followed "${p}shared")"
done

# A binary file that changed again: the forge has no diff to compare.
r checkout -q -B proposal "$second"; printf 'a\0b' > "$remote/src/logo.bin"; commit Logo; propose
t_status "a review of a change with a binary file" 0 review logo git-one
t_eq "a new binary file has no diff to undo" 'full: the forge has no text diff of files that changed since: src/logo.bin' "$(scope logo)"
echo again >> "$remote/src/pay.txt"; commit 'Text only'; propose
t_status "a review when the binary file stayed as it was" 0 review text logo
t_eq "covers the changes" 'changes src/pay.txt' "$(scope text) $(delta_paths text)"

# A line that changed or went has no place in the new head. A report of an
# older version names the thread on the comment only.
r checkout -q -B proposal "$second"; sed -i.bak '3s/.*/amount/' "$remote/src/pay.txt"; rm -f "$remote/src/pay.txt.bak"; commit Reworded; propose
echo '{"comments":[{"path":"src/pay.txt","side":"new","line":3,"body":"High: The amount is not checked.","key":"finding-old"}]}' > "$reviews/git-two/report.json"
t_status "a review after the finding's line changed" 0 review reworded git-two
t_eq "the thread is known, the line is not" 'finding-old null:null' "$(followed reworded)"
r rm -q src/pay.txt; commit Without; propose
t_status "a review after its file went" 0 review without git-two
t_eq "neither is it then" 'finding-old null:null' "$(followed without)"

# Whatever cannot be relied on makes the review a full one, never a failed one.
r checkout -q -B proposal "$second"; propose
jq '.findings=[]' "$reviews/git-one/handoff.json" > "$T_SCRATCH/changed"
cp -f "$reviews/git-one/handoff.json" "$T_SCRATCH/kept"
digest_of_kept="$(ruby -rjson -rdigest -e 'puts Digest::SHA256.hexdigest(JSON.generate(JSON.parse(File.binread(ARGV[0]))))' "$T_SCRATCH/kept")"
cp -f "$T_SCRATCH/changed" "$reviews/git-one/handoff.json"
t_status "changed earlier findings do not stop the review" 0 review tampered git-one "{\"bf.previous_handoff\":\"$digest_of_kept\"}"
t_contains "they are not used" 'full: the findings of the earlier review git-one do not match its record' "$(scope tampered)"
t_status "nor are their threads" 1 test -e "$reviews/tampered/inputs/followed.json"
cp -f "$T_SCRATCH/kept" "$reviews/git-one/handoff.json"
chmod -R u+w "$reviews/git-one/inputs"; rm -rf "$reviews/git-one/inputs"
t_status "neither do missing earlier files" 0 review cleaned git-one
t_eq "the reason is recorded" 'full: the files of the earlier review git-one are gone' "$(scope cleaned)"
t_done
