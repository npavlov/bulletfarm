. "$(dirname "$0")/../helpers.sh"
t_scratch
# Verification runs the commands as this city's gates do.
export BULLETFARM_CITY_DIR="$T_SCRATCH/verify-city"
mkdir -p "$BULLETFARM_CITY_DIR" && : > "$BULLETFARM_CITY_DIR/city.toml"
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

# The commands run in a gate's environment: HOME is the city, the operator's
# variables are absent and programs come from the city's recorded PATH.
mkdir -p "$T_SCRATCH/tools" "$T_SCRATCH/home"
printf '#!/bin/sh\necho made\n' > "$T_SCRATCH/tools/widget-gen"
chmod +x "$T_SCRATCH/tools/widget-gen"
touch "$T_SCRATCH/home/library"
profile() { printf 'schema = 1\nlanguages = []\n[surfaces]\nall = ["**"]\n[commands]\ntest = %s\n' "$(jq -n --arg c "$1" '$c')" > "$p"; }
outside() { env HOME="$T_SCRATCH/home" PROJECT_SETTING=on PATH="$T_SCRATCH/tools:$PATH" /bin/bash "$T_ROOT/lib/profile.sh" verify "$p" "$r" "$report"; }
profile "test \"\$HOME\" = '$BULLETFARM_CITY_DIR' && test -z \"\${PROJECT_SETTING:-}\" && test -z \"\$(git config --global user.name)\""
t_status "HOME is the city and no variable of the shell passes" 0 outside
profile 'test -f ~/library'
t_status "what only the operator's home has fails" 1 outside
t_contains "and the reason says that it is the environment" "test failed (exit 1). It passes in the environment this verification was started from, but not in a gate's, where HOME is $BULLETFARM_CITY_DIR" "$(jq -r .failure "$report")"
profile 'false'
t_status "a command that fails anywhere" 1 outside
t_eq "is only that" 'test failed (exit 1)' "$(jq -r .failure "$report")"
profile 'widget-gen'
mkdir -p "$BULLETFARM_CITY_DIR/.gc/bulletfarm"
ruby_dir="$(dirname "$(type -P ruby)")"
echo "$ruby_dir:/usr/bin:/bin" > "$BULLETFARM_CITY_DIR/.gc/bulletfarm/gate-path"
t_status "a program outside the PATH of gates" 1 outside
t_contains "is named" 'test failed (exit 127): gates do not find widget-gen on their PATH. It passes in the environment' "$(jq -r .failure "$report")"
echo "$T_SCRATCH/tools:$ruby_dir:/usr/bin:/bin" > "$BULLETFARM_CITY_DIR/.gc/bulletfarm/gate-path"
t_status "one only the gates find" 0 verify
rm -f "$BULLETFARM_CITY_DIR/.gc/bulletfarm/gate-path"

# A killed verifier cannot clean up; the next one of the rig does. One that
# still runs keeps its worktree.
trees() { git -C "$r" worktree list --porcelain | sed -n 's|^worktree \(.*/bf-profile-.*\)/worktree$|\1|p'; }
started() { for _ in $(seq 100); do [ -f "$1" ] && return; sleep 0.1; done; return 1; }
profile "touch '$T_SCRATCH/killed'; sleep 5"
/bin/bash "$T_ROOT/lib/profile.sh" verify "$p" "$r" "$T_SCRATCH/killed.json" 2>/dev/null & pid=$!
started "$T_SCRATCH/killed"; left="$(trees)"
kill -9 "$pid"; wait "$pid" 2>/dev/null
t_eq "a killed verifier leaves its worktree" yes "$([ -n "$left" ] && [ -d "$left/worktree" ] && echo yes)"
profile "touch '$T_SCRATCH/alive'; sleep 4"
/bin/bash "$T_ROOT/lib/profile.sh" verify "$p" "$r" "$T_SCRATCH/alive.json" 2>/dev/null & pid=$!
started "$T_SCRATCH/alive"
t_eq "the next one removes it" no "$([ -e "$left" ] && echo yes || echo no)"
other="$T_SCRATCH/other.toml"; sed 's/^test = .*/test = "true"/' "$p" > "$other"
t_status "another verification meanwhile" 0 /bin/bash "$T_ROOT/lib/profile.sh" verify "$other" "$r" "$T_SCRATCH/other.json"
wait "$pid"
t_eq "leaves the running one alone" 'true' "$(jq .passed "$T_SCRATCH/alive.json")"
t_eq "nothing is left" '' "$(trees)"
t_done
