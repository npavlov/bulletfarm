. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/worktree.sh"
t_scratch
rig="$T_SCRATCH/rig"
remote="$T_SCRATCH/remote.git"
base="$T_SCRATCH/path with spaces"
city="$T_SCRATCH/city"
mkdir -p "$city"
git init -q --bare --initial-branch=main "$remote" || exit 1
git clone -q "$remote" "$rig" || exit 1
export GIT_AUTHOR_NAME=Demo GIT_AUTHOR_EMAIL=demo@example.test GIT_COMMITTER_NAME=Demo GIT_COMMITTER_EMAIL=demo@example.test
mkdir -p "$rig/.bulletfarm"
cat > "$rig/.bulletfarm/profile.toml" <<'PROFILE'
schema = 1
languages = []
[surfaces]
project = ["**"]
[commands]
test = "test -f verified"
PROFILE
echo before > "$rig/feature"
touch "$rig/verified"
git -C "$rig" add . && git -C "$rig" commit -qm base && git -C "$rig" push -q origin main || exit 1
run="$(bf_worktree_run "$rig" "$base" run-a main "$(git -C "$rig" rev-parse HEAD)")" || exit 1
update() { bf_worktree_update "$city" demo "$rig" "$base" run-a main demo-a.1 full; }
t_status "unconfirmed profile cannot run merge checks" 1 update
approval="$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"
mkdir -p "$(dirname "$approval")"
ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$rig/.bulletfarm/profile.toml" > "$approval"
t_status "unchanged target still runs gates" 0 update
rm -f "$run/verified"
git -C "$run" commit -qam "Break verification"
t_status "failed profile command fails update" 1 update
touch "$run/verified"
echo ours > "$run/feature"
git -C "$run" add . && git -C "$run" commit -qm feature
echo theirs > "$rig/feature"
git -C "$rig" commit -qam target && git -C "$rig" push -q origin main
cat > "$T_SCRATCH/fake-gc" <<'FAKE'
#!/bin/bash
printf '%s\n' "$@" > "$BF_TEST_ROUTING"
FAKE
chmod +x "$T_SCRATCH/fake-gc"
GC_BIN="$T_SCRATCH/fake-gc"
export BF_TEST_ROUTING="$T_SCRATCH/routing"
t_status "conflict schedules a gc step" 0 update
t_contains "routes to integrator" "resolver=demo/bulletfarm.integrator" "$(cat "$BF_TEST_ROUTING")"
t_contains "attaches to stable source" "demo-a.1" "$(cat "$BF_TEST_ROUTING")"
gate="$(sed -n 's/^gate=//p' "$BF_TEST_ROUTING")"
t_status "gate refuses unmerged checkout" 1 "$gate"
echo resolved > "$run/feature"
git -C "$run" add feature && git -C "$run" commit -qm resolved
t_status "gate accepts resolved merge and checks" 0 "$gate"
mv -f "$approval" "$approval.old"
t_status "saved conflict gate also requires approval" 1 "$gate"
t_done
