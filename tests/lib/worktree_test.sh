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
t_done
