# Contract: bf_worktree_update merges a target commit into a run checkout at
# its published commit and says what the checkout holds; repeating it changes
# nothing; bf_worktree_update_undo puts the published commit back. Checks and
# publication belong to the gate (tests/commands/update_test.sh).
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/worktree.sh"
t_scratch
rig="$T_SCRATCH/rig"; base="$T_SCRATCH/path with spaces"
export GIT_AUTHOR_NAME=Demo GIT_AUTHOR_EMAIL=demo@example.test GIT_COMMITTER_NAME=Demo GIT_COMMITTER_EMAIL=demo@example.test
git init -q -b main "$rig" || exit 1
echo before > "$rig/feature"
git -C "$rig" add . && git -C "$rig" commit -qm base || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
run="$(bf_worktree_run "$rig" "$base" run-a main "$start" 2>/dev/null)" || exit 1
echo ours > "$run/ours" && git -C "$run" add . && git -C "$run" commit -qm feature || exit 1
published="$(git -C "$run" rev-parse HEAD)"
update() { bf_worktree_update "$rig" "$base" run-a "$published" "$1" 2>/dev/null; }
t_eq 'a target already contained changes nothing' "current/$published" "$(update "$start")/$(git -C "$run" rev-parse HEAD)"
echo target > "$rig/target" && git -C "$rig" add . && git -C "$rig" commit -qm target || exit 1
clean="$(git -C "$rig" rev-parse HEAD)"
echo local > "$run/local"
t_status 'local files stop the update' 1 update "$clean"
t_eq 'and stay' local "$(cat "$run/local")"
rm -f "$run/local"
# A project hook that refuses every commit does not stop the merge.
printf '#!/bin/sh\nexit 1\n' > "$rig/.git/hooks/pre-merge-commit"; chmod +x "$rig/.git/hooks/pre-merge-commit"
t_eq 'a clean merge' merged "$(update "$clean")"
merge="$(git -C "$run" rev-parse HEAD)"
t_eq 'is a merge commit of both' "$published $clean" "$(git -C "$run" show -s --format=%P HEAD)"
t_eq 'repeating it keeps that commit' "merged/$merge" "$(update "$clean")/$(git -C "$run" rev-parse HEAD)"
t_status 'undo a clean merge' 0 bf_worktree_update_undo "$rig" "$base" run-a "$published"
t_eq 'back at the published commit' "$published" "$(git -C "$run" rev-parse HEAD)"
echo theirs > "$rig/ours" && git -C "$rig" add . && git -C "$rig" commit -qm conflict || exit 1
conflict="$(git -C "$rig" rev-parse HEAD)"
t_eq 'a conflict' conflict "$(update "$conflict")"
t_eq 'repeating it keeps the merge in progress' "conflict/$conflict" "$(update "$conflict")/$(git -C "$run" rev-parse MERGE_HEAD)"
t_status 'another target is refused meanwhile' 1 update "$clean"
t_status 'undo a conflicting merge' 0 bf_worktree_update_undo "$rig" "$base" run-a "$published"
t_eq 'clean at the published commit' "$published/" "$(git -C "$run" rev-parse HEAD)/$(git -C "$run" status --porcelain)"
echo more > "$run/more" && git -C "$run" add . && git -C "$run" commit -qm more || exit 1
t_status 'a checkout past its published commit is refused' 1 update "$clean"
t_done
