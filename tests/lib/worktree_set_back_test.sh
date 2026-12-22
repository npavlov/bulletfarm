# Contract: after an aborted round every checkout of the run is back at the
# published revision, and nothing the round left is lost: commits, changes,
# new files and a merge in progress are on a branch, ignored files stay.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/worktree.sh"
t_scratch
S="$T_SCRATCH"; rig="$S/rig"; base="$S/trees"
export GIT_CONFIG_GLOBAL="$S/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name Example && git config --global user.email fixture@example.invalid
git init -q --bare "$S/origin" && git init -q -b main "$rig" || exit 1
echo one > "$rig/file"; echo '*.local' > "$rig/.gitignore"
git -C "$rig" add . && git -C "$rig" commit -qm Start && git -C "$rig" remote add origin "$S/origin" || exit 1
start="$(git -C "$rig" rev-parse HEAD)"
tree="$(bf_worktree_run "$rig" "$base" demo main "$start" 2>/dev/null)" || exit 1
echo two > "$tree/file" && git -C "$tree" commit -qam Published && git -C "$tree" push -q origin HEAD || exit 1
published="$(git -C "$tree" rev-parse HEAD)"
unit="$(bf_worktree_unit "$rig" "$base" demo api 2>/dev/null)" || exit 1
save=bulletfarm/aborted/demo/rework-1/run
back() { bf_worktree_set_back "$rig" "$base" demo "$published" "$save" "$@"; }
at() { git -C "$1" rev-parse HEAD; }
clean() { git -C "$1" status --porcelain --untracked-files=all; }
shown() { git -C "$rig" show "$1" 2>&1; }

t_status 'a checkout the round did not touch' 0 back
t_eq 'saves nothing' '' "$T_OUT"

echo three > "$tree/file" && git -C "$tree" commit -qam 'Round commit' || exit 1
echo four > "$tree/file"; echo new > "$tree/new file"; echo mine > "$tree/settings.local"
t_status 'a checkout with commits and changes' 0 back
t_eq 'names the branch that has them' "$save" "$T_OUT"
t_eq 'and is at the published revision' "$published" "$(at "$tree")"
t_eq 'clean' '' "$(clean "$tree")"
t_eq 'on its own branch' refs/heads/bulletfarm/run-demo "$(git -C "$tree" symbolic-ref HEAD)"
t_eq 'the change is saved' four "$(shown "$save:file")"
t_eq 'the new file too' new "$(shown "$save:new file")"
t_eq 'on top of the round'\''s commit' three "$(shown "$save~1:file")"
t_eq 'an ignored file stays in the checkout' mine "$(cat "$tree/settings.local")"
t_status 'and is on no branch' 128 git -C "$rig" cat-file -e "$save:settings.local"

# Interrupted after the branch was written: the repeat finds it.
git -C "$tree" reset -q --hard "$save"
t_status 'the same work again' 0 back
t_eq 'reuses its branch' "$save" "$T_OUT"
echo five > "$tree/file"
t_status 'other work' 0 back
t_eq 'gets another branch' "$save-2" "$T_OUT"

git -C "$rig" branch -q other "$start"
git -C "$rig" worktree add -q "$S/other" other 2>/dev/null
echo theirs > "$S/other/file" && git -C "$S/other" commit -qam Theirs || exit 1
git -C "$tree" merge -q other >/dev/null 2>&1
save=bulletfarm/aborted/demo/update-1/run
t_status 'a merge in progress' 0 back
t_eq 'is saved with both parents' "$published $(git -C "$rig" rev-parse other)" "$(git -C "$rig" show -s --format=%P "$save")"
t_status 'and over' 1 git -C "$tree" rev-parse -q --verify MERGE_HEAD
t_eq 'with a clean checkout' "$published/" "$(at "$tree")/$(clean "$tree")"

save=bulletfarm/aborted/demo/rework-1/unit-api
t_status 'a unit at an earlier revision without work' 0 back api
echo unit > "$unit/unit.txt" && git -C "$unit" add . && git -C "$unit" commit -qm 'Unit work' || exit 1
t_status 'a unit with work' 0 back api
t_eq 'is saved' unit "$(shown "$save:unit.txt")"
t_eq 'and set back' "$published" "$(at "$unit")"

# A file the round stopped tracking and now ignores must not be overwritten.
save=bulletfarm/aborted/demo/rework-2/run
printf '*.local\nfile\n' > "$tree/.gitignore"
git -C "$tree" rm -q --cached file && git -C "$tree" add .gitignore && git -C "$tree" commit -qm 'Ignore file' || exit 1
echo precious > "$tree/file"
t_status 'an ignored file in the way of the published one' 1 back
t_eq 'is not overwritten' precious "$(cat "$tree/file")"
t_contains 'the round is saved all the same' "$save" "$T_OUT"
rm -f "$tree/file"
t_status 'without it the checkout goes back' 0 back

# A person moved the branch on origin: their checkout is not touched.
echo hand > "$tree/file" && git -C "$tree" commit -qam 'By hand' && git -C "$tree" push -q origin HEAD || exit 1
t_status 'work already on origin' 1 back
t_contains 'is left where it is' 'has moved past the published revision' "$T_OUT"
t_eq 'untouched' hand "$(cat "$tree/file")"
t_done
