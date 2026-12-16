#!/usr/bin/env bash
# Build immutable review inputs in the city. Only the review checkout has a
# Git database; this command never writes to the rig's own checkout.
set -eu
set -o pipefail
dir="$(cd "$(dirname "$0")/../.." && pwd -P)"
[ "$#" -eq 4 ] || { echo 'usage: checkout.sh CITY RIG INTAKE WORKSPACE' >&2; exit 2; }
city="$(cd "$1" && pwd -P)"
rig="$2"; intake="$3"; workspace="$(cd "$4" && pwd -P)"
[[ "$rig" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ && "$intake" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || exit 2
[ "$workspace" = "$city/.gc/bulletfarm/reviews/$rig/$intake" ] || { echo 'checkout: unexpected workspace' >&2; exit 2; }
meta="$("${GC_BIN:-gc}" --city "$city" --rig "$rig" bd show "$intake" --json | jq -ce --arg id "$intake" 'if type=="array" then .[0] else . end | select(.id==$id) | .metadata')"
field() { jq -er --arg key "bf.$1" '.[$key] | select(. != null) | tostring' <<< "$meta"; }
forge="$(field forge)"; host="$(field host)"; repo="$(field repository)"; number="$(field change_number)"; head_sha="$(field head_sha)"
[[ "$host" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?$ && "$repo" =~ ^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)+$ && "$number" =~ ^[1-9][0-9]*$ ]] || exit 2
case "/$repo/" in */../*|*/./*) exit 2 ;; esac
[[ "$head_sha" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]] || exit 2
case "$forge" in
  github) ref="refs/pull/$number/head" ;;
  gitlab) ref="refs/merge-requests/$number/head" ;;
  *) exit 2 ;;
esac
read_forge() { /bin/bash "$dir/lib/forge.sh" --forge "$forge" --repo "$repo" --host "$host" "$@"; }

# Publish the checkout, diff and paths in a single rename. A duplicate
# collector may reuse that immutable snapshot. Its head must match exactly.
inputs="$workspace/inputs"
check_inputs() {
  [ ! -L "$inputs" ] && [ -f "$inputs/changes.json" ] && [ -f "$inputs/diff.patch" ] &&
    [ ! -L "$inputs/target" ] && git -C "$inputs/target" rev-parse --verify --quiet HEAD >/dev/null &&
    [ "$(git -C "$inputs/checkout" rev-parse --verify HEAD)" = "$head_sha" ]
}
if [ -d "$inputs" ]; then check_inputs || { echo 'checkout: existing inputs do not match the review' >&2; exit 1; }; exit 0; fi
stage="$(mktemp -d "$workspace/.inputs.XXXXXX")"
cleanup() {
  if [ -d "$stage" ]; then
    find "$stage" -type d -exec chmod u+w {} +
    rm -rf "$stage"
  fi
}
trap cleanup EXIT
export GIT_TERMINAL_PROMPT=0
git init -q "$stage/checkout"
git -C "$stage/checkout" -c core.hooksPath=/dev/null fetch --quiet --no-recurse-submodules --no-tags --depth=1 "https://$host/$repo.git" "$ref"
[ "$(git -C "$stage/checkout" rev-parse --verify 'FETCH_HEAD^{commit}')" = "$head_sha" ] ||
  { echo 'checkout: proposal head changed before review' >&2; exit 1; }
git -C "$stage/checkout" -c core.hooksPath=/dev/null checkout --quiet --no-recurse-submodules --detach "$head_sha"
# The rig's rules come from the branch the change targets, never from the change:
# its author would otherwise write the reviewers' instructions (lib/rules.sh).
target="$(read_forge get-pr "$number" | jq -er '.target_branch | strings')"
git check-ref-format "refs/heads/$target" || { echo 'checkout: invalid target branch' >&2; exit 1; }
git init -q "$stage/target"
git -C "$stage/target" -c core.hooksPath=/dev/null fetch --quiet --no-recurse-submodules --no-tags --depth=1 "https://$host/$repo.git" "refs/heads/$target"
git -C "$stage/target" -c core.hooksPath=/dev/null checkout --quiet --no-recurse-submodules --detach FETCH_HEAD
same_head() { [ "$(read_forge get-pr "$number" | jq -er .head_sha)" = "$head_sha" ]; }
same_head || { echo 'checkout: proposal head changed before reading the diff' >&2; exit 1; }
read_forge changed-paths "$number" > "$stage/changes.json"
read_forge diff "$number" --raw > "$stage/diff.patch"
same_head || { echo 'checkout: proposal head changed while reading the diff' >&2; exit 1; }
find "$stage" \( -type f -o -type d \) -exec chmod a-w {} +
# rename(2), unlike mv into an existing directory, never nests the stage.
ruby --disable-gems -e 'begin; File.rename(*ARGV); rescue Errno::EEXIST, Errno::ENOTEMPTY; end' "$stage" "$inputs"
check_inputs
