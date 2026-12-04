. "$(dirname "$0")/../helpers.sh"
t_scratch
r="$T_SCRATCH/rig"
git init -q "$r"
printf 'original\n' > "$r/source"
git -C "$r" add source
git -C "$r" -c user.name=Example -c user.email=dev@example.org commit -qm 'initial'
p="$T_SCRATCH/proposed.toml"
report="$T_SCRATCH/report.json"
cat > "$p" <<'PROFILE'
schema = 1
languages = []
[surfaces]
all = ["**"]
[commands]
stop = "test -f started"
start = "touch started && sleep 30"
test = "test -f source"
format = "echo changed > source"
[surface_commands.all]
lint = "test -f source"
PROFILE
verify() { /bin/bash "$T_ROOT/lib/profile.sh" verify "$p" "$r" "$report"; }
t_status "successful verification" 0 verify
t_eq "success and command order" 'true test,format,surface_commands.all.lint,start,stop' "$(jq -r '(.passed|tostring)+" "+([.commands[].name]|join(","))' "$report")"
t_eq "start recorded alive" 'running' "$(jq -r '.commands[]|select(.name=="start")|.outcome' "$report")"
t_eq "commands run in separate checkout" original "$(cat "$r/source")"
t_eq "report binds revision" "$(git -C "$r" rev-parse HEAD)" "$(jq -r .revision "$report")"
t_eq "fresh checkout removed" 1 "$(git -C "$r" worktree list --porcelain | grep -c '^worktree ')"
sed 's/test -f source/exit 37/; s/touch started \&\& sleep 30/touch started/' "$p" > "$p.next"
mv -f "$p.next" "$p"
t_status "failed verification" 1 verify
t_eq "actual exit code" 37 "$(jq '.commands[]|select(.name=="test")|.exit_code' "$report")"
t_eq "remaining command ran after failure" 'passed' "$(jq -r '.commands[]|select(.name=="stop")|.outcome' "$report")"
t_eq "durations recorded" true "$(jq 'all(.commands[]; .duration_ms >= 0)' "$report")"
sed 's/exit 37/sleep 30/' "$p" > "$p.next" && mv -f "$p.next" "$p"
t_status "time limit" 1 env BULLETFARM_VERIFY_TIMEOUT=1 /bin/bash "$T_ROOT/lib/profile.sh" verify "$p" "$r" "$report"
t_eq "timed out command identified" timeout "$(jq -r '.commands[]|select(.name=="test")|.outcome' "$report")"
t_done
