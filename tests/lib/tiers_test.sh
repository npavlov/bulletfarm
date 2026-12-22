# Contract: lib/tiers.sh — agents name tiers; the providers file maps exactly
# the tiers for every harness; unknown tiers are refused everywhere.
. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/tiers.sh"

t_scratch
S="$T_SCRATCH"

valid() { if bf_tier_valid "$1"; then echo yes; else echo no; fi; }
t_eq "strong" yes "$(valid strong)"
t_eq "standard" yes "$(valid standard)"
t_eq "cheap" yes "$(valid cheap)"
t_eq "a model is not a tier" no "$(valid opus)"
t_eq "empty" no "$(valid '')"
t_eq "case matters" no "$(valid Strong)"

# The shipped template is sound.
t_status "shipped providers.toml" 0 bf_check_providers "$T_ROOT/city/providers.toml"
t_status "shipped agents" 0 bf_check_agent_tiers "$T_ROOT"

# Break the template in each way that matters.
P="$T_ROOT/city/providers.toml"

# The shipped Claude mapping: Opus plans, reviews and implements, Sonnet
# assists. Fable and Haiku are not used.
claude_model() {
  _bf_model_choices "$P" claude | awk -F '\t' -v t="$1" '
    $1 == t { m = $2; sub(/.*"--model",[[:space:]]*"/, "", m); sub(/".*/, "", m); print m }'
}
t_eq "Claude strong is Opus" claude-opus-5-6 "$(claude_model strong)"
t_eq "Claude standard is Opus" claude-opus-5-6 "$(claude_model standard)"
t_eq "Claude cheap is Sonnet" claude-sonnet-5-6 "$(claude_model cheap)"
t_eq "no Claude tier maps to a Haiku model" "" "$(_bf_model_choices "$P" claude | grep -i haiku || true)"
haiku_roles=""
for f in "$T_ROOT"/agents/*/agent.toml; do
  m="$(claude_model "$(_bf_agent_model "$f")")"
  case "$m" in
    ''|*[Hh]aiku*) haiku_roles="$haiku_roles $(basename "$(dirname "$f")")=${m:-none}" ;;
  esac
done
t_eq "every role resolves to a non-Haiku Claude model" "" "$haiku_roles"
grep -v '"cheap"' "$P" | sed 's/title_model = "cheap"/title_model = "standard"/' > "$S/missing.toml"
t_status "a missing tier" 1 bf_check_providers "$S/missing.toml"
t_contains "names harness and tier" "[providers.claude] does not map tier 'cheap'" "$T_OUT"

sed 's/value = "standard"/value = "medium"/' "$P" > "$S/extra.toml"
t_status "a non-tier choice" 1 bf_check_providers "$S/extra.toml"
t_contains "names the bad choice" "model choice 'medium' is not a tier" "$T_OUT"

awk '/^\[providers.codex\]/ { skip = 1 } /^\[providers.claude\]/ { skip = 0 } !skip' "$P" \
  | grep -v 'providers.codex' > "$S/nocodex.toml"
t_status "a missing harness" 1 bf_check_providers "$S/nocodex.toml"
t_contains "names the harness" "no [providers.codex]" "$T_OUT"

sed 's/^default = "standard"/default = "sonnet"/' "$P" > "$S/default.toml"
t_status "a default that is not a tier" 1 bf_check_providers "$S/default.toml"
t_contains "names the default" "the model option's default 'sonnet' is not a tier" "$T_OUT"

sed 's/^default = "standard"/default = ""/' "$P" > "$S/nodefault.toml"
t_status "no default tier" 1 bf_check_providers "$S/nodefault.toml"

sed 's/^option_defaults = { permission_mode/option_defaults = { model = "standard", permission_mode/' "$P" > "$S/deadmodel.toml"
t_status "a model in option_defaults" 1 bf_check_providers "$S/deadmodel.toml"
t_contains "explains it is ignored" "option_defaults.model ('standard') is ignored by gc" "$T_OUT"

sed 's/flag_args = \["--model", "gpt-5.6-luna", /flag_args = [/' "$P" > "$S/noflag.toml"
t_status "a tier without --model" 1 bf_check_providers "$S/noflag.toml"

t_status "no file" 1 bf_check_providers "$S/absent.toml"

# --- reasoning effort --------------------------------------------------------
effort() { if bf_effort_valid "$1"; then echo yes; else echo no; fi; }
for e in low medium high xhigh max; do t_eq "effort $e" yes "$(effort "$e")"; done
t_eq "a tier is not an effort" no "$(effort strong)"
t_eq "no effort" no "$(effort '')"

# The owner's defaults (AGENTS.md): strong high, standard high, cheap medium,
# the same on both harnesses, in the form each harness takes.
for h in claude codex; do
  t_eq "$h strong effort" high "$(bf_tier_effort "$P" "$h" strong)"
  t_eq "$h standard effort" high "$(bf_tier_effort "$P" "$h" standard)"
  t_eq "$h cheap effort" medium "$(bf_tier_effort "$P" "$h" cheap)"
done
t_contains "Claude Code takes --effort" '"--effort", "medium"' "$(_bf_model_choices "$P" claude)"
t_contains "Codex takes model_reasoning_effort" '"-c", "model_reasoning_effort=medium"' "$(_bf_model_choices "$P" codex)"
t_eq "Claude standard model" claude-opus-5-6 "$(bf_tier_model "$P" claude standard)"
t_eq "Codex cheap model" gpt-5.6-luna "$(bf_tier_model "$P" codex cheap)"

# No role starts without an explicit effort: every role's tier carries one on
# every harness, and a role's own override is a known level.
no_effort=""
for f in "$T_ROOT"/agents/*/agent.toml; do
  role="$(basename "$(dirname "$f")")"
  for h in claude codex; do
    e="$(_bf_agent_option "$f" effort)"
    [ -n "$e" ] || e="$(bf_tier_effort "$P" "$h" "$(_bf_agent_model "$f")")"
    bf_effort_valid "$e" || no_effort="$no_effort $role/$h"
  done
done
t_eq "every role starts with an explicit effort on both harnesses" "" "$no_effort"
for h in claude codex; do
  t_eq "$h: gc's built-in effort option is dropped" 1 \
    "$(_bf_option_entries "$P" "$h" | awk -F '\t' '$1 == "effort" && $2 == 1 { n++ } END { print n + 0 }')"
done

sed 's/"claude-opus-5-6", "--effort", "high"/"claude-opus-5-6"/' "$P" > "$S/noeffort.toml"
t_status "a tier without an effort" 1 bf_check_providers "$S/noeffort.toml"
t_contains "names the tier" "[providers.claude] tier 'standard' must set exactly one effort" "$T_OUT"

sed 's/"gpt-5.6-sol", "-c", "model_reasoning_effort=high"/"gpt-5.6-sol", "--effort", "high"/' "$P" > "$S/codexflag.toml"
t_status "a Claude effort flag on Codex" 1 bf_check_providers "$S/codexflag.toml"
t_contains "names the Codex form" "[providers.codex] tier 'strong' must set exactly one effort in its flag_args (-c model_reasoning_effort=<level>" "$T_OUT"

sed 's/"claude-sonnet-5-6", "--effort", "medium"/"claude-sonnet-5-6", "--effort", "medium", "--effort", "low"/' "$P" > "$S/twoeffort.toml"
t_status "two efforts on one tier" 1 bf_check_providers "$S/twoeffort.toml"

sed '/value = "strong"/s/"claude-opus-5-6", "--effort", "high"/"claude-opus-5-6", "--effort", "extreme"/' "$P" > "$S/badeffort.toml"
t_status "an unknown effort" 1 bf_check_providers "$S/badeffort.toml"
t_contains "names the level" "tier 'strong' effort 'extreme' is not one of" "$T_OUT"

awk '/^key = "effort"$/ { k = 1 } k && /^omit = true$/ { k = 0; next } /^key = "model"$/ { k = 0 } { print }' "$P" > "$S/noomit.toml"
t_status "gc's effort option kept" 1 bf_check_providers "$S/noomit.toml"
t_contains "explains the built-in default" "no omit = true entry for the effort option" "$T_OUT"

# Move each harness's effort override before its model option.
awk '
  /^\[\[providers\.[a-z]+\.options_schema\]\]$/ { flush(); hdr = $0; buf = ""; next }
  /^\[/ || /^# --- / { flush(); print; next }
  hdr != "" { buf = buf $0 "\n"; next }
  { print }
  function flush() {
    if (hdr == "") return
    if (buf ~ /key = "model"\nlabel = "Model tier"/) { held = hdr "\n" buf }
    else if (buf ~ /key = "effort"\nlabel = "Effort override"/) { printf "%s\n%s%s", hdr, buf, held; held = "" }
    else printf "%s\n%s", hdr, buf
    hdr = ""; buf = ""
  }
  END { flush(); printf "%s", held }
' "$P" > "$S/order.toml"
t_contains "the reordered file still has the override" 'label = "Effort override"' "$(cat "$S/order.toml")"
t_status "an override before the model option" 1 bf_check_providers "$S/order.toml"
t_contains "explains the order" "the effort override option must be declared after the model option" "$T_OUT"

awk '/^label = "Effort override"$/ { o = 1 } o && /^default = ""$/ { print "default = \"max\""; o = 0; next } { print }' "$P" > "$S/effdefault.toml"
t_status "an effort override default" 1 bf_check_providers "$S/effdefault.toml"
t_contains "explains it overrides every tier" "the effort option's default 'max' would override every tier's effort" "$T_OUT"

grep -v '{ value = "xhigh"' "$P" > "$S/nolevel.toml"
t_status "an effort level missing from the override" 1 bf_check_providers "$S/nolevel.toml"
t_contains "names the level" "the effort override option has no choice 'xhigh'" "$T_OUT"

sed 's/flag_args = \["--effort", "low"\]/flag_args = ["--effort", "high"]/' "$P" > "$S/mismatch.toml"
t_status "an override that renders another level" 1 bf_check_providers "$S/mismatch.toml"
t_contains "names the choice" "effort choice 'low' must render --effort low" "$T_OUT"

sed 's/^option_defaults = { permission_mode = "unrestricted" }/option_defaults = { permission_mode = "unrestricted", effort = "low" }/' "$P" > "$S/deadeffort.toml"
t_status "an effort in option_defaults" 1 bf_check_providers "$S/deadeffort.toml"
t_contains "explains it is ignored" "option_defaults.effort ('low') is ignored by gc" "$T_OUT"

grep -v '^env = { CLAUDE_CODE_EFFORT_LEVEL = "", ' "$P" > "$S/nopin.toml"
t_status "Claude Code's effort variable not pinned" 1 bf_check_providers "$S/nopin.toml"
t_contains "names the variable" 'must pin env CLAUDE_CODE_EFFORT_LEVEL = ""' "$T_OUT"
sed 's/^env = { CLAUDE_CODE_EFFORT_LEVEL = "", .*/[providers.claude.env]\nCLAUDE_CODE_EFFORT_LEVEL = ""\n[providers.claude]/' "$P" > "$S/pintable.toml"
t_eq "the pin is read from an env table too" "set:" "$(_bf_provider_env "$S/pintable.toml" claude CLAUDE_CODE_EFFORT_LEVEL)"
sed 's/^env = { CLAUDE_CODE_EFFORT_LEVEL = "", /env = { CLAUDE_CODE_EFFORT_LEVEL = "max", /' "$P" > "$S/pinmax.toml"
t_status "Claude Code's effort variable set" 1 bf_check_providers "$S/pinmax.toml"

# Claude Code agents start without anything of the operator's own.
grep -v '^args_append = ' "$P" > "$S/noargs.toml"
t_status "agents that load the operator's setup" 1 bf_check_providers "$S/noargs.toml"
t_contains "names the settings flag" 'args_append must hold "--setting-sources", "project"' "$T_OUT"
t_contains "names the connector flag" 'args_append must hold "--strict-mcp-config"' "$T_OUT"
sed 's/^args_append = .*/args_append = ["--setting-sources", "user,project", "--strict-mcp-config"]/' "$P" > "$S/usersource.toml"
t_status "the user's settings source among others" 1 bf_check_providers "$S/usersource.toml"
sed 's/^args_append = .*/args_append = ["--setting-sources", "project"]/' "$P" > "$S/connectors.toml"
t_status "the operator's MCP servers" 1 bf_check_providers "$S/connectors.toml"
t_not_contains "reports only what is missing" '--setting-sources' "$T_OUT"
sed 's/, CLAUDE_CODE_DISABLE_AUTO_MEMORY = "1"//' "$P" > "$S/memory.toml"
t_status "memory kept between runs" 1 bf_check_providers "$S/memory.toml"
t_contains "names the variable" 'CLAUDE_CODE_DISABLE_AUTO_MEMORY = "1"' "$T_OUT"

# Only Manual QA has a browser, and the option it names exists.
browsers=""
for f in "$T_ROOT"/agents/*/agent.toml; do
  b="$(_bf_agent_option "$f" browser)"
  [ -z "$b" ] || browsers="$browsers$(basename "$(dirname "$f")")=$b "
done
t_eq "the one role with a browser" "manual-qa=playwright " "$browsers"
t_contains "the browser option offers it" playwright "$(_bf_option_choices "$P" claude browser | cut -f1)"
t_eq "its MCP configuration is JSON with a pinned version" 1 \
  "$(sed -n "s/.*\"--mcp-config\", '\(.*\)'\].*/\1/p" "$P" | jq '[.mcpServers.playwright.args[] | select(test("^@playwright/mcp@[0-9.]+$"))] | length')"

# What the operator's settings may hold that an agent needs: names, no values.
printf '{"apiKeyHelper":"/x","effortLevel":"max","env":{"ANTHROPIC_BASE_URL":"https://example.invalid","HTTPS_PROXY":"p","OTHER":"1"}}\n' > "$S/settings.json"
t_eq "login, provider and proxy are named" "apiKeyHelper, env.ANTHROPIC_BASE_URL, env.HTTPS_PROXY" "$(bf_claude_personal_access "$S/settings.json")"
printf '{"effortLevel":"max","env":{"OTHER":"1"}}\n' > "$S/settings.json"
t_eq "other settings are not" "" "$(bf_claude_personal_access "$S/settings.json")"
t_eq "no settings file" "" "$(bf_claude_personal_access "$S/absent.json")"

# Agents: a model name, a missing tier, the [option_defaults] table form.
mkdir -p "$S/pack/agents/a" "$S/pack/agents/b" "$S/pack/agents/c"
printf 'scope = "rig"\noption_defaults = { model = "opus" }\n' > "$S/pack/agents/a/agent.toml"
printf 'scope = "rig"\n' > "$S/pack/agents/b/agent.toml"
printf 'scope = "rig"\n\n[option_defaults]\nmodel = "cheap"\n' > "$S/pack/agents/c/agent.toml"
mkdir -p "$S/pack/agents/d" "$S/pack/agents/e"
printf 'scope = "rig"\noption_defaults = { model = "cheap", effort = "extreme" }\n' > "$S/pack/agents/d/agent.toml"
printf 'scope = "rig"\n\n[option_defaults]\nmodel = "cheap"\neffort = "low"\n' > "$S/pack/agents/e/agent.toml"
t_status "bad agents" 1 bf_check_agent_tiers "$S/pack"
t_contains "a model is refused" "agent 'a': model 'opus' is not a tier" "$T_OUT"
t_contains "no tier is refused" "agent 'b': option_defaults.model must name a tier" "$T_OUT"
t_not_contains "table form accepted" "agent 'c'" "$T_OUT"
t_contains "an unknown effort override is refused" "agent 'd': effort 'extreme' is not one of" "$T_OUT"
t_not_contains "a known effort override is accepted" "agent 'e'" "$T_OUT"
t_eq "a role's effort override is read" low "$(_bf_agent_option "$S/pack/agents/e/agent.toml" effort)"
t_eq "the inline form is read" extreme "$(_bf_agent_option "$S/pack/agents/d/agent.toml" effort)"
t_status "no agents at all" 1 bf_check_agent_tiers "$S/empty"

# Tiers a city maps unlike the pack: an earlier default can be moved, the
# operator's own choice stays, and nothing else in the file changes.
t_eq "the shipped file does not differ from itself" "" "$(bf_tier_differences "$P" "$P")"
former="$(printf '%s\n' "$BF_FORMER_TIERS" | while read -r h t m e; do [ "$m $e" != "$(bf_tier_model "$P" "$h" "$t") $(bf_tier_effort "$P" "$h" "$t")" ] || echo "$h $t"; done)"
t_eq "no current default is listed as an earlier one" "" "$former"
sed -e '/value = "strong"/s/claude-opus-5-6/claude-fable-5-2/' \
    -e '/value = "standard"/s/"claude-opus-5-6", "--effort", "high"/"claude-opus-5-5", "--effort", "max"/' \
    -e '/value = "cheap"/s/claude-sonnet-5-6/claude-sonnet-5-5/' \
    -e 's/gpt-5.6-luna/my-codex-model/' -e '$s/$/ # my own note/' "$P" > "$S/older.toml"
chmod 600 "$S/older.toml"
t_eq "each difference and whose it is" "$(printf '%s\n' 'former claude strong' 'own claude standard' 'former claude cheap' 'own codex cheap')" \
  "$(bf_tier_differences "$S/older.toml" "$P" | cut -f1-3 | tr '\t' ' ')"
cp -f "$S/older.toml" "$S/moved.toml"
t_status "apply the defaults" 0 bf_apply_tier_defaults "$S/moved.toml" "$P"
t_eq "says what moved" "$(printf '%s\n' 'providers.toml: claude strong is claude-opus-5-6 high (was claude-fable-5-2 high)' 'providers.toml: claude cheap is claude-sonnet-5-6 medium (was claude-sonnet-5-5 medium)')" "$T_OUT"
t_eq "only those two lines changed" "$(sed -e 's/claude-fable-5-2/claude-opus-5-6/' -e 's/claude-sonnet-5-5/claude-sonnet-5-6/' "$S/older.toml")" "$(cat "$S/moved.toml")"
t_eq "the file keeps its mode" "-rw-------" "$(ls -l "$S/moved.toml" | cut -c1-10)"
t_eq "the operator's own choices are left" "$(printf '%s\n' 'own claude standard' 'own codex cheap')" "$(bf_tier_differences "$S/moved.toml" "$P" | cut -f1-3 | tr '\t' ' ')"
t_status "a second time there is nothing to do" 0 bf_apply_tier_defaults "$S/moved.toml" "$P"
t_eq "and it says nothing" "" "$T_OUT"

# The role table: from the pack's files, and from gc's resolved config, where
# a city patch can override a role's effort or move it to another harness.
mkdir -p "$S/city"
cp -f "$P" "$S/city/providers.toml"
printf '[workspace]\nprovider = "claude"\n' > "$S/city/city.toml"
table="$(bf_role_table "$T_ROOT" "$S/city" demo)"
t_contains "files: architect" "$(printf 'architect\tclaude\tstrong\tclaude-opus-5-6\thigh\t')" "$table"
t_contains "files: integrator" "$(printf 'integrator\tclaude\tcheap\tclaude-sonnet-5-6\tmedium\t')" "$table"
t_eq "files: one row per role" "$(ls "$T_ROOT"/agents/*/agent.toml | wc -l | tr -d ' ')" "$(printf '%s\n' "$table" | wc -l | tr -d ' ')"
config='{"config":{"Workspace":{"Provider":"claude"},"Agents":[
  {"Name":"tester","Dir":"demo","Provider":"","OptionDefaults":{"model":"standard","effort":"low"}},
  {"Name":"integrator","Dir":"demo","Provider":"codex","OptionDefaults":{"model":"cheap"}},
  {"Name":"architect","Dir":"other","Provider":"","OptionDefaults":{"model":"cheap"}}]}}'
table="$(bf_role_table "$T_ROOT" "$S/city" demo "$config")"
t_contains "config: a role override" "$(printf 'tester\tclaude\tstandard\tclaude-opus-5-6\tlow\tlow')" "$table"
t_contains "config: another harness" "$(printf 'integrator\tcodex\tcheap\tgpt-5.6-luna\tmedium\t')" "$table"
t_contains "config: another rig is ignored" "$(printf 'architect\tclaude\tstrong\tclaude-opus-5-6\thigh\t')" "$table"
printf '[workspace]\nprovider = "none"\n' > "$S/city/city.toml"
t_contains "an unknown harness resolves nothing" "$(printf 'solo\tnone\tstandard\t\t\t')" "$(bf_role_table "$T_ROOT" "$S/city" demo)"

t_done
