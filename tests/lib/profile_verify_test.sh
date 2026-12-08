. "$(dirname "$0")/../helpers.sh"
t_scratch
r="$T_SCRATCH/rig"
git init -q "$r"
printf 'original\n' > "$r/source"
git -C "$r" add source
git -C "$r" -c user.name=Example -c user.email=dev@example.org commit -qm 'initial'
p="$T_SCRATCH/proposed.toml"
report="$T_SCRATCH/report.json"
marker="$T_SCRATCH/started"
cat > "$p" <<PROFILE
schema = 1
languages = []
[surfaces]
all = ["**"]
[commands]
stop = "test -f '$marker'"
start = "touch '$marker' && sleep 30"
test = "test -f source"
format = "grep -q original source"
[surface_commands.all]
lint = "test -f source"
PROFILE
verify() { /bin/bash "$T_ROOT/lib/profile.sh" verify "$p" "$r" "$report"; }
t_status "successful verification" 0 verify
t_eq "success and command order" 'true test,format,surface_commands.all.lint,start,stop' "$(jq -r '(.passed|tostring)+" "+([.commands[].name]|join(","))' "$report")"
t_eq "clean commands record no changes" '[null,[],0]' "$(jq -c '[.failure, .dirty, ([.commands[].dirty[]]|length)]' "$report")"
t_eq "start recorded alive" 'running' "$(jq -r '.commands[]|select(.name=="start")|.outcome' "$report")"
t_eq "report binds revision" "$(git -C "$r" rev-parse HEAD)" "$(jq -r .revision "$report")"
t_eq "fresh checkout removed" 1 "$(git -C "$r" worktree list --porcelain | grep -c '^worktree ')"

# The gates require a clean tree after their commands, so verification does too.
sed 's/^format = .*/format = "echo changed > source"/' "$p" |
  awk '{print} /^\[commands\]$/ {print "build = \"mkdir -p out/bin && printf x > out/bin/tool\""}' > "$p.next" && mv -f "$p.next" "$p"
t_status "untracked and modified files fail verification" 1 verify
t_contains "failure on stderr" 'build left changes in the worktree: out/bin/tool' "$T_OUT"
t_eq "untracked file attributed to build" '["out/bin/tool"]' "$(jq -c '.commands[]|select(.name=="build")|.dirty' "$report")"
t_eq "tracked change attributed to format" '["source"]' "$(jq -c '.commands[]|select(.name=="format")|.dirty' "$report")"
t_eq "other commands stay clean" '[]' "$(jq -c '[.commands[]|select(.name!="build" and .name!="format")|.dirty[]]' "$report")"
t_eq "commands themselves passed" true "$(jq '[.commands[]|select(.name=="build" or .name=="format")|.outcome=="passed"]|all' "$report")"
t_eq "overall result" 'false ["out/bin/tool","source"]' "$(jq -c '.passed' "$report") $(jq -c '.dirty' "$report")"
t_contains "reason names the build path" 'build left changes in the worktree: out/bin/tool' "$(jq -r .failure "$report")"
t_contains "reason names the tracked path" 'format left changes in the worktree: source' "$(jq -r .failure "$report")"
t_eq "commands run in separate checkout" original "$(cat "$r/source")"
t_eq "dirty checkout removed" 1 "$(git -C "$r" worktree list --porcelain | grep -c '^worktree ')"

# A later command changing an already dirty file is named too.
sed 's/^lint = .*/lint = "printf y >> out\/bin\/tool"/' "$p" > "$p.next" && mv -f "$p.next" "$p"
t_status "rewrite of a dirty file" 1 verify
t_eq "second writer attributed" '["out/bin/tool"]' "$(jq -c '.commands[]|select(.name=="surface_commands.all.lint")|.dirty' "$report")"

# A clean tree again, then a failing command.
awk '/^build = / {next} {print}' "$p" | sed 's/^format = .*/format = "grep -q original source"/; s/^lint = .*/lint = "test -f source"/' > "$p.next" && mv -f "$p.next" "$p"
t_status "clean commands pass again" 0 verify
sed 's/test -f source/exit 37/; s/ \&\& sleep 30//' "$p" > "$p.next" && mv -f "$p.next" "$p"
t_status "failed verification" 1 verify
t_eq "actual exit code" 37 "$(jq '.commands[]|select(.name=="test")|.exit_code' "$report")"
t_contains "failure reason" 'test failed (exit 37)' "$(jq -r .failure "$report")"
t_eq "remaining command ran after failure" 'passed' "$(jq -r '.commands[]|select(.name=="stop")|.outcome' "$report")"
t_eq "durations recorded" true "$(jq 'all(.commands[]; .duration_ms >= 0)' "$report")"
sed 's/exit 37/sleep 30/' "$p" > "$p.next" && mv -f "$p.next" "$p"
t_status "time limit" 1 env BULLETFARM_VERIFY_TIMEOUT=1 /bin/bash "$T_ROOT/lib/profile.sh" verify "$p" "$r" "$report"
t_eq "timed out command identified" timeout "$(jq -r '.commands[]|select(.name=="test")|.outcome' "$report")"
t_done
