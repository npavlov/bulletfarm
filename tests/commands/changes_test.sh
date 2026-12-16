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
seq 1 40 > "$rig/long.txt"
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
t_eq 'no selected file without a path' null "$(jq -c .selected <<< "$T_OUT")"
t_eq 'head commit recorded' "$(git -C "$tree" rev-parse HEAD)" "$(jq -r .headCommit <<< "$T_OUT")"
t_eq 'run branch recorded' "bulletfarm/run-$run" "$(jq -r .branch <<< "$T_OUT")"
t_eq 'committed scope' committed "$(jq -r '.files[] | select(.path == "committed.txt") | .scope' <<< "$T_OUT")"
t_eq 'staged scope' uncommitted "$(jq -r '.files[] | select(.path == "staged.txt") | .scope' <<< "$T_OUT")"
t_eq 'unstaged scope' uncommitted "$(jq -r '.files[] | select(.path == "unstaged.txt") | .scope' <<< "$T_OUT")"
t_eq 'uncommitted rename scope' uncommitted "$(jq -r '.files[] | select(.path == "new.txt") | .scope' <<< "$T_OUT")"
t_eq 'untracked scope' untracked "$(jq -r '.files[] | select(.path == "untracked.txt") | .scope' <<< "$T_OUT")"
t_eq 'committed counts' '1 0' "$(jq -r '.files[] | select(.path == "committed.txt") | "\(.added) \(.removed)"' <<< "$T_OUT")"
t_eq 'deletion counts' '0 1' "$(jq -r '.files[] | select(.path == "deleted.txt") | "\(.added) \(.removed)"' <<< "$T_OUT")"
t_eq 'untracked counts' '1 0' "$(jq -r '.files[] | select(.path == "untracked.txt") | "\(.added) \(.removed)"' <<< "$T_OUT")"
t_eq 'binary has no counts' 'false false' "$(jq -r '.files[] | select(.path == "binary.dat") | "\(has("added")) \(has("removed"))"' <<< "$T_OUT")"
t_eq 'totals' '7 4 1' "$(jq -r '"\(.totals.files) \(.totals.added) \(.totals.removed)"' <<< "$T_OUT")"
t_status 'text output' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run"
t_contains 'text totals and scopes' '7 files, +4 -1; 1 committed, 5 uncommitted, 1 untracked' "$T_OUT"
t_contains 'text row counts and scope' "$(printf 'modified\t+1 -0\tcommitted\tcommitted.txt')" "$T_OUT"
t_status 'context out of range' 2 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path committed.txt --context 2
t_status 'context not a number' 2 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path committed.txt --context lots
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
sed 's/^20$/twenty/' "$tree/long.txt" > "$tree/long.tmp" && mv -f "$tree/long.tmp" "$tree/long.txt"
t_status 'default context' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path long.txt --json
t_eq 'default context has three lines each side' 7 "$(jq -r .selected.patch <<< "$T_OUT" | grep -v '^+++' | grep -c '^[ +]')"
t_status 'all context' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path long.txt --context all --json
t_eq 'all context has every line' 40 "$(jq -r .selected.patch <<< "$T_OUT" | grep -v '^+++' | grep -c '^[ +]')"
t_status 'ten lines of context' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path long.txt --context 10 --json
t_eq 'ten lines around the change' 21 "$(jq -r .selected.patch <<< "$T_OUT" | grep -v '^+++' | grep -c '^[ +]')"
t_eq 'small patch is not truncated' null "$(jq -r .selected.truncated <<< "$T_OUT")"
awk 'BEGIN { for (i = 0; i < 20000; i++) printf "line %06d of a long generated file with enough text to pass the cap\n", i }' > "$tree/huge.txt"
t_status 'huge untracked patch' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --path huge.txt --json
t_eq 'huge patch truncated' true "$(jq -r .selected.truncated <<< "$T_OUT")"
t_eq 'huge patch full length' 20006 "$(jq -r .selected.lines <<< "$T_OUT")"
t_eq 'huge patch under the cap' yes "$(jq -j .selected.patch <<< "$T_OUT" | wc -c | awk '{ print ($1 <= 1048576) ? "yes" : "no" }')"
t_eq 'huge patch ends at a whole line' yes "$(jq -j .selected.patch <<< "$T_OUT" | tail -c 1 | od -An -c | grep -q '\\n' && printf yes || printf no)"
rm -f "$tree/huge.txt"
# Rework starts again from the published head; the change under review stays the whole feature.
git -C "$tree" stash -q -u
cp -f "$BF_CHANGES_STATE" "$T_SCRATCH/state.saved"
printf '[{"id":"%s","issue_type":"convoy","metadata":{"bf.rig":"demo","bf.flow":"direct","bf.start_commit":"%s","bf.implementation_base":"%s","bf.rework_generation":"1"}}]\n' \
  "$run" "$baseline" "$(git -C "$tree" rev-parse HEAD)" > "$BF_CHANGES_STATE"
t_status 'reworked run' 0 "$T_ROOT/bin/bulletfarm" --city "$city" --rig demo changes "$run" --json
t_eq 'reworked run still shows its published change' "$baseline committed.txt" "$(jq -r '"\(.baseCommit) \([.files[].path] | join(" "))"' <<< "$T_OUT")"
cp -f "$T_SCRATCH/state.saved" "$BF_CHANGES_STATE"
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
