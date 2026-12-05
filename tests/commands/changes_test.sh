. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"
rig="$T_SCRATCH/rig"
base="$T_SCRATCH/worktrees"
export BULLETFARM_WORKTREE_BASE="$base"
run=demo-run
mkdir -p "$city/.gc" "$rig"
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$rig" > "$city/.gc/site.toml"
git init -q "$rig"
git -C "$rig" config user.name Fixture
git -C "$rig" config user.email fixture@example.invalid
printf 'committed\n' > "$rig/committed.txt"
printf 'staged\n' > "$rig/staged.txt"
printf 'unstaged\n' > "$rig/unstaged.txt"
printf 'rename\n' > "$rig/old.txt"
printf 'delete\n' > "$rig/deleted.txt"
printf 'a\0b' > "$rig/binary.dat"
git -C "$rig" add .
git -C "$rig" commit -qm Base
baseline="$(git -C "$rig" rev-parse HEAD)"
git -C "$rig" worktree add -q -b bulletfarm/run-$run "$base/$run/run" "$baseline"
tree="$base/$run/run"
printf 'committed change\n' >> "$tree/committed.txt"
git -C "$tree" add committed.txt
git -C "$tree" commit -qm Committed
printf 'staged change\n' >> "$tree/staged.txt"
git -C "$tree" add staged.txt
printf 'unstaged change\n' >> "$tree/unstaged.txt"
printf 'new\n' > "$tree/untracked.txt"
git -C "$tree" mv old.txt new.txt
git -C "$tree" rm -q deleted.txt
printf 'c\0d' > "$tree/binary.dat"
export BF_CHANGES_STATE="$T_SCRATCH/state.json"
printf '[{"id":"%s","issue_type":"convoy","metadata":{"bf.rig":"demo","bf.flow":"direct","bf.implementation_base":"%s"}}]\n' "$run" "$baseline" > "$BF_CHANGES_STATE"
cat > "$T_SCRATCH/gc" <<'FAKE'
#!/bin/bash
/bin/cat "$BF_CHANGES_STATE"
FAKE
chmod +x "$T_SCRATCH/gc"
export GC_BIN="$T_SCRATCH/gc"
t_status 'changes reads every worktree state' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --json
t_eq 'ready state' ready "$(jq -r .state <<< "$T_OUT")"
t_eq 'all change classes' 'modified modified deleted renamed modified modified added' "$(jq -r '[.files[].status] | join(" ")' <<< "$T_OUT")"
t_eq 'all paths' 'binary.dat committed.txt deleted.txt new.txt staged.txt unstaged.txt untracked.txt' "$(jq -r '[.files[].path] | join(" ")' <<< "$T_OUT")"
t_eq 'rename origin' old.txt "$(jq -r '.files[] | select(.path == "new.txt") | .oldPath' <<< "$T_OUT")"
t_eq 'binary detected' true "$(jq -r '.files[] | select(.path == "binary.dat") | .binary' <<< "$T_OUT")"
t_status 'selected committed patch' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path committed.txt --json
t_contains 'committed patch content' '+committed change' "$(jq -r .selected.patch <<< "$T_OUT")"
t_status 'selected staged patch' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path staged.txt --json
t_contains 'staged patch content' '+staged change' "$(jq -r .selected.patch <<< "$T_OUT")"
t_status 'selected unstaged patch' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path unstaged.txt --json
t_contains 'unstaged patch content' '+unstaged change' "$(jq -r .selected.patch <<< "$T_OUT")"
t_status 'selected untracked patch' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path untracked.txt --json
t_contains 'untracked patch content' '+new' "$(jq -r .selected.patch <<< "$T_OUT")"
t_status 'selected binary patch' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path binary.dat --json
t_eq 'selected binary state' true "$(jq -r .selected.binary <<< "$T_OUT")"
t_status 'selected rename patch' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path new.txt --json
t_contains 'rename patch header' 'rename from old.txt' "$(jq -r .selected.patch <<< "$T_OUT")"
t_status 'selected deletion patch' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path deleted.txt --json
t_contains 'deletion patch content' '-delete' "$(jq -r .selected.patch <<< "$T_OUT")"
git -C "$tree" reset -q --hard "$baseline"
git -C "$tree" clean -qfd
t_status 'empty run is distinct' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --json
t_eq 'empty state' empty "$(jq -r .state <<< "$T_OUT")"
git -C "$rig" worktree remove --force "$tree"
t_status 'missing worktree is not created' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --json
t_eq 'worktree unavailable state' worktree_unavailable "$(jq -r .state <<< "$T_OUT")"
t_eq 'worktree remains absent' no "$(test -e "$tree" && printf yes || printf no)"
printf '[{"id":"%s","issue_type":"convoy","metadata":{"bf.rig":"demo","bf.flow":"direct"}}]\n' "$run" > "$BF_CHANGES_STATE"
t_status 'legacy baseline is explicit' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --json
t_eq 'baseline unavailable state' baseline_unavailable "$(jq -r .state <<< "$T_OUT")"
t_done
