# Contract: a run keeps the profile it started with. Approving a changed
# profile while a run is in progress leaves that run's gates working with the
# profile its worktrees carry (bf.profile_sha256 on the run), while a run
# dispatched afterwards uses the newly confirmed one. A worktree whose profile
# matches neither is refused. gc is a stub that answers bd show from a file.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/profile.sh"
t_scratch
S="$T_SCRATCH"
city="$S/city"; rig="$S/rig"; base="$S/trees"
mkdir -p "$city/.gc/bulletfarm/profiles/demo" "$rig/.bulletfarm" "$base" "$S/bin"
cat > "$S/bin/gc" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$S/gc.log"
[ "\$5 \$6" = "bd show" ] || exit 1
jq -c --arg id "\$7" '[.[\$id] // empty]' "$S/beads.json"
EOF
chmod +x "$S/bin/gc"
export GC_BIN="$S/bin/gc"
digest() { ruby -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$1"; }
confirm() { digest "$1" > "$city/.gc/bulletfarm/profiles/demo/confirmed.sha256"; }

git init -q -b main "$rig"
git -C "$rig" config user.name Example
git -C "$rig" config user.email fixture@example.invalid
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["**"]\n[commands]\ntest="true"\n' > "$rig/.bulletfarm/profile.toml"
git -C "$rig" add . && git -C "$rig" commit -qm "First profile"
old="$(digest "$rig/.bulletfarm/profile.toml")"
confirm "$rig/.bulletfarm/profile.toml"

# A run dispatched now pins the confirmed digest; its worktrees check it out.
run_tree="$base/demo-old/run"; unit_tree="$base/demo-old/units/api"
git -C "$rig" worktree add -q -b bulletfarm/run-demo-old "$run_tree" main
git -C "$rig" worktree add -q -b bulletfarm/unit-demo-old/api "$unit_tree" main
jq -n --arg old "$old" '{"demo-old":{id:"demo-old",issue_type:"convoy",status:"open",metadata:{"bf.rig":"demo","bf.profile_sha256":$old}},
  "demo-legacy":{id:"demo-legacy",issue_type:"convoy",status:"open",metadata:{"bf.rig":"demo"}},
  "demo-other":{id:"demo-other",issue_type:"convoy",status:"open",metadata:{"bf.rig":"another","bf.profile_sha256":$old}}}' > "$S/beads.json"
: > "$S/gc.log"
t_status 'run worktree reads the confirmed profile' 0 bf_profile_confirmed_json "$city" demo "$run_tree"
t_eq 'no run lookup while the digest is the confirmed one' '' "$(cat "$S/gc.log")"

# The operator approves a changed profile and commits it on the target branch.
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["**"]\n[commands]\ntest="true"\nlint="true"\n' > "$rig/.bulletfarm/profile.toml"
git -C "$rig" add . && git -C "$rig" commit -qm "Second profile"
new="$(digest "$rig/.bulletfarm/profile.toml")"
confirm "$rig/.bulletfarm/profile.toml"

t_status 'the run in progress still reads its own profile' 0 bf_profile_confirmed_json "$city" demo "$run_tree"
t_eq 'with its own commands' '["test"]' "$(jq -c '.commands | keys' <<< "$T_OUT")"
t_status 'its unit gate still runs its checks' 0 bf_profile_checks run-checks "$city" demo "$unit_tree"
t_contains 'the run was looked up by its branch' 'bd show demo-old --json' "$(cat "$S/gc.log")"
t_status 'the design check of the run passes too' 0 /bin/bash "$T_ROOT/lib/profile.sh" confirmed "$city" demo "$run_tree"

# A new run starts from the new commit and uses the newly confirmed profile.
new_tree="$base/demo-new/run"
git -C "$rig" worktree add -q -b bulletfarm/run-demo-new "$new_tree" main
jq --arg new "$new" '. + {"demo-new":{id:"demo-new",issue_type:"convoy",status:"open",metadata:{"bf.rig":"demo","bf.profile_sha256":$new}}}' "$S/beads.json" > "$S/beads.next" && mv -f "$S/beads.next" "$S/beads.json"
t_status 'a new run reads the new profile' 0 bf_profile_confirmed_json "$city" demo "$new_tree"
t_eq 'with the new commands' '["lint","test"]' "$(jq -c '.commands | keys' <<< "$T_OUT")"

# Only the digest recorded on the owning run is accepted.
printf 'schema=1\nlanguages=[]\n[surfaces]\nsource=["**"]\n[commands]\ntest="exit 0"\n' > "$run_tree/.bulletfarm/profile.toml"
t_status 'an edited profile in the run worktree is refused' 1 bf_profile_confirmed_json "$city" demo "$run_tree"
t_contains 'naming the profile the run started with' "differs from the profile its run started with (${old:0:12})" "$T_OUT"
git -C "$run_tree" checkout -q -- .bulletfarm/profile.toml
legacy_tree="$base/demo-legacy/run"
git -C "$rig" worktree add -q -b bulletfarm/run-demo-legacy "$legacy_tree" main~1
t_status 'a run with no recorded digest accepts only the confirmed profile' 1 bf_profile_confirmed_json "$city" demo "$legacy_tree"
t_contains 'as before' 'rig profile changed after confirmation' "$T_OUT"
other_tree="$base/demo-other/run"
git -C "$rig" worktree add -q -b bulletfarm/run-demo-other "$other_tree" main~1
t_status "another rig's run does not lend its digest" 1 bf_profile_confirmed_json "$city" demo "$other_tree"
detached="$S/detached"
git -C "$rig" worktree add -q --detach "$detached" main~1
t_status 'a detached checkout is on no run' 1 bf_profile_confirmed_json "$city" demo "$detached"
t_status 'unless the caller names the run' 0 bf_profile_confirmed_json "$city" demo "$detached" demo-old

# A Code Review checks out any head detached, such as one from before the
# approval. It reads the rig's confirmed profile, never the change's copy.
printf '[[rig]]\nname = "demo"\npath = "%s"\n' "$rig" > "$city/.gc/site.toml"
unset BULLETFARM_RIG_DIR GC_RIG GC_RIG_ROOT
t_status "a review reads the rig's confirmed profile" 0 /bin/bash "$T_ROOT/lib/profile.sh" installed "$city" demo
t_eq 'with the commands confirmed now' '["lint","test"]' "$(jq -c '.commands | keys' <<< "$T_OUT")"
t_status 'an unknown rig has none' 2 /bin/bash "$T_ROOT/lib/profile.sh" installed "$city" nowhere
for prompt in "$T_ROOT/agents/review-triage/prompt.template.md" "$T_ROOT/template-fragments/rules.template.md"; do
  t_contains "${prompt#"$T_ROOT/"} tells a review to use it" 'installed' "$(cat "$prompt")"
done
t_not_contains "triage never checks the change's copy" 'profile.sh" confirmed' "$(cat "$T_ROOT/agents/review-triage/prompt.template.md")"
printf '\n' >> "$rig/.bulletfarm/profile.toml"
t_status 'an unconfirmed edit in the rig checkout is refused' 1 /bin/bash "$T_ROOT/lib/profile.sh" installed "$city" demo
git -C "$rig" checkout -q -- .bulletfarm/profile.toml
t_done
