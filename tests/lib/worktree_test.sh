. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/worktree.sh"
t_scratch
rig="$T_SCRATCH/rig"
remote="$T_SCRATCH/repo.git"
base="$T_SCRATCH/trees"
git init -q --bare --initial-branch=main "$remote" || exit 1
git clone -q "$remote" "$rig" || exit 1
git -C "$rig" -c user.name=Demo -c user.email=demo@example.test commit --allow-empty -qm root || exit 1
git -C "$rig" push -q origin main || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
git clone -q "$remote" "$T_SCRATCH/peer" || exit 1
git -C "$T_SCRATCH/peer" -c user.name=Demo -c user.email=demo@example.test commit --allow-empty -qm latest
git -C "$T_SCRATCH/peer" push -q origin main
printf 'local work' > "$rig/dirty-file"

run="$(bf_worktree_run "$rig" "$base" run-a main "$start")" || exit 1
t_eq "run starts at recorded commit" root "$(git -C "$run" log -1 --format=%s)"
t_eq "rig kept original head" root "$(git -C "$rig" log -1 --format=%s)"
t_eq "rig kept dirty files" "local work" "$(cat "$rig/dirty-file")"
git -C "$run" -c user.name=Demo -c user.email=demo@example.test commit --allow-empty -qm design
unit="$(bf_worktree_unit "$rig" "$base" run-a storage)" || exit 1
t_eq "unit starts after design" design "$(git -C "$unit" log -1 --format=%s)"
t_eq "unit has own branch" bulletfarm/unit-run-a/storage "$(git -C "$unit" branch --show-current)"
t_eq "retry reuses run" "$run" "$(bf_worktree_run "$rig" "$base" run-a main "$start")"
t_eq "retry reuses unit" "$unit" "$(bf_worktree_unit "$rig" "$base" run-a storage)"
t_status "unsafe id" 2 bf_worktree_unit "$rig" "$base" run-a ../wrong
ln -s "$rig" "$T_SCRATCH/link"
t_status "no worktree under rig" 1 bf_worktree_run "$rig" "$T_SCRATCH/link/inside" x main "$start"
t_status "no directory created inside rig" 1 test -e "$rig/inside"
t_status "preserve unpublished unit" 1 bf_worktree_remove "$rig" "$base" run-a storage
git -C "$unit" push -q origin HEAD:refs/heads/completed
printf 'local note' > "$unit/note"
t_status "preserve untracked edits" 1 bf_worktree_remove "$rig" "$base" run-a storage
t_eq "edit survived refusal" 'local note' "$(cat "$unit/note")"
rm -f "$unit/note"
t_status "remove units before run" 1 bf_worktree_remove "$rig" "$base" run-a
t_status "remove published clean unit" 0 bf_worktree_remove "$rig" "$base" run-a storage
t_status "removal is repeatable" 0 bf_worktree_remove "$rig" "$base" run-a storage
t_status "remove published clean run" 0 bf_worktree_remove "$rig" "$base" run-a
t_status "run branch removed" 1 git -C "$rig" show-ref --verify --quiet refs/heads/bulletfarm/run-run-a

# The city was lost with its worktrees: the rig keeps the branches, still
# registered at directories that are gone. A new base checks them out again.
run="$(bf_worktree_run "$rig" "$base" run-b main "$start")" || exit 1
git -C "$run" -c user.name=Demo -c user.email=demo@example.test commit --allow-empty -qm design
unit="$(bf_worktree_unit "$rig" "$base" run-b api)" || exit 1
git -C "$unit" -c user.name=Demo -c user.email=demo@example.test commit --allow-empty -qm "unit work"
t_status "a branch checked out elsewhere is not taken" 1 bf_worktree_run "$rig" "$T_SCRATCH/second" run-b main "$start"
t_eq "the live checkout keeps it" "$run" "$(bf_worktree_run "$rig" "$base" run-b main "$start")"
rm -rf "$base"
run="$(bf_worktree_run "$rig" "$T_SCRATCH/recovered" run-b main "$start")" || exit 1
t_eq "a lost run checkout returns at its own tip" design "$(git -C "$run" log -1 --format=%s)"
unit="$(bf_worktree_unit "$rig" "$T_SCRATCH/recovered" run-b api)" || exit 1
t_eq "a lost unit checkout keeps its commits" "unit work" "$(git -C "$unit" log -1 --format=%s)"
# A run of a lost city that is aborted instead (bf-1rk.3.19): cleanup has no
# checkout to remove, forgets git's record of it, and keeps a branch whose
# commits exist nowhere else.
rm -rf "$T_SCRATCH/recovered"
t_status "a lost unit with unpublished commits keeps its branch" 3 bf_worktree_remove "$rig" "$base" run-b api
t_contains "and says which" "kept branch bulletfarm/unit-run-b/api, whose commits are not on origin" "$T_OUT"
t_eq "with its commits" "unit work" "$(git -C "$rig" log -1 --format=%s bulletfarm/unit-run-b/api)"
t_eq "no record of the lost checkouts is left" 0 "$(git -C "$rig" worktree list --porcelain | grep -c 'bulletfarm/')"
t_status "repeating it says the same" 3 bf_worktree_remove "$rig" "$base" run-b api
git -C "$rig" push -q origin bulletfarm/unit-run-b/api
t_status "published, the branch goes" 0 bf_worktree_remove "$rig" "$base" run-b api
t_status "and the run's, whose commits origin now has" 0 bf_worktree_remove "$rig" "$base" run-b
t_eq "no branch of the run is left" "" "$(git -C "$rig" for-each-ref refs/heads/bulletfarm/)"
elsewhere="$(bf_worktree_run "$rig" "$T_SCRATCH/elsewhere" run-d main "$start")" || exit 1
t_status "a branch checked out under another base is no lost checkout" 1 bf_worktree_remove "$rig" "$base" run-d
t_contains "and is left to that checkout" "is checked out somewhere else than" "$T_OUT"
t_eq "which is untouched" bulletfarm/run-run-d "$(git -C "$elsewhere" branch --show-current)"
stray="$(git -C "$rig" -c user.name=Demo -c user.email=demo@example.test commit-tree -m stray "$(git -C "$rig" rev-parse 'HEAD^{tree}')")"
git -C "$rig" branch bulletfarm/run-run-c "$stray"
t_status "an unrelated branch of that name is refused" 1 bf_worktree_run "$rig" "$T_SCRATCH/recovered" run-c main "$start"
t_contains "naming it" "existing branch bulletfarm/run-run-c is unrelated" "$T_OUT"
# A project that tracks its own .beads/ (bf-1rk.3.85): no checkout of a run has it
# on disk, and every commit still carries it.
id=(-c user.name=Demo -c user.email=demo@example.test)
tracked="$T_SCRATCH/tracked"
git init -q -b main "$tracked" && mkdir "$tracked/.beads" || exit 1
printf 'issue-prefix: wid\n' > "$tracked/.beads/config.yaml"; printf 'widget\n' > "$tracked/README"
git -C "$tracked" add . && git "${id[@]}" -C "$tracked" commit -qm base || exit 1
start="$(git -C "$tracked" rev-parse HEAD)"; project="$(git -C "$tracked" rev-parse HEAD:.beads)"
run="$(bf_worktree_run "$tracked" "$T_SCRATCH/hidden" run-c main "$start")" || exit 1
unit="$(bf_worktree_unit "$tracked" "$T_SCRATCH/hidden" run-c api)" || exit 1
for tree in "$run" "$unit"; do
  t_status "no .beads/ in ${tree##*/}" 1 test -e "$tree/.beads"
  t_eq "nothing to commit in ${tree##*/}" "" "$(git -C "$tree" status --porcelain --untracked-files=all)"
done
printf 'code\n' > "$unit/code"; git -C "$unit" add -A && git "${id[@]}" -C "$unit" commit -qm code
t_eq "a commit carries the project's .beads/ unchanged" "$project" "$(git -C "$unit" rev-parse HEAD:.beads)"
t_eq "and holds only the work" code "$(git -C "$unit" diff --name-only "$start" HEAD)"
printf 'more: 1\n' >> "$tracked/.beads/config.yaml"; git "${id[@]}" -C "$tracked" commit -qam 'change a setting'
t_status "the target branch merges" 0 git "${id[@]}" -C "$unit" merge -q --no-edit main
t_eq "with its .beads/" "$(git -C "$tracked" rev-parse main:.beads)" "$(git -C "$unit" rev-parse HEAD:.beads)"
t_status "still none on disk" 1 test -e "$unit/.beads"
rm -rf "$T_SCRATCH/hidden/run-c/units"
unit="$(bf_worktree_unit "$tracked" "$T_SCRATCH/hidden" run-c api)" || exit 1
t_status "none in a checkout made again" 1 test -e "$unit/.beads"
t_eq "the project's own checkout keeps its files" "" "$(git -C "$tracked" status --porcelain)"
t_status "and has them on disk" 0 test -f "$tracked/.beads/config.yaml"

t_done
