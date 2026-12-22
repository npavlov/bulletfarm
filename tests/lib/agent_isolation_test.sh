# Contract: the settings a city gives its Claude Code agents (bf-1rk.3.43).
# Claude Code counts instruction files of every directory above a worktree as
# project files, so ~/.claude/CLAUDE.md reaches agents whose city or rig is
# under the operator's home unless the city's settings leave it out.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
unset BULLETFARM_WORKTREE_BASE CLAUDE_CONFIG_DIR
. "$T_ROOT/lib/cli.sh"
. "$T_ROOT/lib/city-dir.sh"
. "$T_ROOT/lib/agent-isolation.sh"

home="$S/home (work)" city="$S/home (work)/cities/main"
mkdir -p "$home/src" "$city/.gc" "$city/worktrees/widget"
git init -q "$home/src/widget"
git init -q "$home/src/widget/modules/nested"
site() { printf '[[rig]]\nname = "%s"\npath = "%s"\n' "$@" > "$city/.gc/site.toml"; }
site widget "$home/src/widget"
settings="$city/.claude/settings.json"
excludes() { jq -r '.claudeMdExcludes[]' "$settings"; }

t_status "write" 0 bf_agent_rules_write "$city"
t_contains "says what the file does" "$settings keeps instruction files outside the rig" "$T_OUT"
# Claude Code's patterns have no escape for ( ) [ ] { }; ? stands for one.
for dir in "$S/home ?work?" "$S/home ?work?/src" "$S/home ?work?/cities/main/worktrees/widget" "$S"; do
  for file in CLAUDE.md CLAUDE.local.md AGENTS.md .claude/CLAUDE.md .claude/AGENTS.md '.claude/rules/**'; do
    t_eq "$dir/$file is left out" 1 "$(excludes | grep -Fxc "$dir/$file")"
  done
done
t_eq "the rig's own files are not" 0 "$(excludes | grep -c 'src/widget')"
t_status "a second time" 0 bf_agent_rules_write "$city"
t_eq "there is nothing to say" "" "$T_OUT"

# Tools no role uses leave the first request, those agents work with stay.
t_eq "the Artifact tool is off" false "$(jq .enableArtifact "$settings")"
t_eq "and Claude Code's chart plugin" false "$(jq '.enabledPlugins["cc-plugin-easel@builtin"]' "$settings")"
t_eq "and tools for a person in the session or on their account" "AskUserQuestion ReportFindings ScheduleWakeup Workflow PushNotification RemoteTrigger SavePlugin SendToProject SendToProjectContext" "$(jq -r '.permissions.deny | join(" ")' "$settings")"

# The operator's own keys and choices stay.
printf '%s\n' '{"theme":"dark","claudeMdExcludes":["/mine/**"],"enableArtifact":true,"enabledPlugins":{"cc-plugin-easel@builtin":true,"notes@market":true},"permissions":{"allow":["Workflow"],"deny":["WebSearch"]}}' > "$settings"
chmod 600 "$settings"
t_status "a file with settings of its own" 0 bf_agent_rules_write "$city"
t_eq "keeps them" 'dark /mine/** true {"cc-plugin-easel@builtin":true,"notes@market":true} ["Workflow"]' \
  "$(jq -r '"\(.theme) \(.claudeMdExcludes[0]) \(.enableArtifact) \(.enabledPlugins | tojson) \(.permissions.allow | tojson)"' "$settings")"
t_eq "an allowed tool is not denied, a denied one stays" "WebSearch AskUserQuestion ReportFindings ScheduleWakeup PushNotification RemoteTrigger SavePlugin SendToProject SendToProjectContext" "$(jq -r '.permissions.deny | join(" ")' "$settings")"
t_eq "and the file's mode" "-rw-------" "$(ls -l "$settings" | cut -c1-10)"
echo '[]' > "$settings"
t_status "a file that is no object" 1 bf_agent_rules_write "$city"
t_eq "is not replaced" "[]" "$(cat "$settings")"
rm -f "$settings"
mkdir -p "$city/hooks" && echo '{"theme":"dark"}' > "$city/hooks/claude.json"
bf_agent_rules_write "$city" >/dev/null
t_eq "settings gc read from hooks/claude.json move along, since this file wins over it" dark "$(jq -r .theme "$settings")"

# What reaches agents without the settings, by name.
mkdir -p "$home/.claude/rules/team"
echo Personal. > "$home/.claude/CLAUDE.md"; echo Personal. > "$home/.claude/rules/team/style.md"
echo Rule. > "$home/src/widget/CLAUDE.md"
t_status "with the settings" 0 bf_agent_rules_leaks "$city"
t_eq "nothing" "" "$T_OUT"
mv -f "$settings" "$S/settings.bak"
t_status "without them" 0 bf_agent_rules_leaks "$city"
t_eq "the operator's files, not the rig's" "$home/.claude/CLAUDE.md
$home/.claude/rules/team/style.md" "$T_OUT"

# A rig inside another rig: the outer one's rules are its own.
site widget "$home/src/widget"
printf '[[rig]]\nname = "nested"\npath = "%s"\n' "$home/src/widget/modules/nested" >> "$city/.gc/site.toml"
bf_agent_rules_write "$city" >/dev/null
t_eq "a rig's own directory is never left out for another" 0 "$(excludes | grep -c 'src/widget')"
rm -f "$settings"
echo Rule. > "$home/src/widget/modules/CLAUDE.md"
site subdir "$home/src/widget/modules"
bf_agent_rules_write "$city" >/dev/null
t_eq "a rig given as a subdirectory counts from its Git root" 0 "$(excludes | grep -c 'src/widget')"

# Trust belongs to the repository's main checkout; only an explicit yes counts.
export CLAUDE_CONFIG_DIR="$S/config"
t_status "no Claude Code configuration" 1 bf_claude_trusts "$home/src/widget"
t_claude_trusts "$S/config" "$home/src/widget"
t_status "a trusted repository" 0 bf_claude_trusts "$home/src/widget"
t_status "a repository inside it is another one" 1 bf_claude_trusts "$home/src/widget/modules/nested"
git -C "$home/src/widget" -c user.name=Fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m Seed
git -C "$home/src/widget" worktree add -q "$S/linked" -b linked
t_status "its worktree" 0 bf_claude_trusts "$S/linked"
t_done
