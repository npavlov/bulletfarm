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

sed 's/flag_args = \["--model", "gpt-5.6-luna"\]/flag_args = []/' "$P" > "$S/noflag.toml"
t_status "a tier without --model" 1 bf_check_providers "$S/noflag.toml"

t_status "no file" 1 bf_check_providers "$S/absent.toml"

# Agents: a model name, a missing tier, the [option_defaults] table form.
mkdir -p "$S/pack/agents/a" "$S/pack/agents/b" "$S/pack/agents/c"
printf 'scope = "rig"\noption_defaults = { model = "opus" }\n' > "$S/pack/agents/a/agent.toml"
printf 'scope = "rig"\n' > "$S/pack/agents/b/agent.toml"
printf 'scope = "rig"\n\n[option_defaults]\nmodel = "cheap"\n' > "$S/pack/agents/c/agent.toml"
t_status "bad agents" 1 bf_check_agent_tiers "$S/pack"
t_contains "a model is refused" "agent 'a': model 'opus' is not a tier" "$T_OUT"
t_contains "no tier is refused" "agent 'b': option_defaults.model must name a tier" "$T_OUT"
t_not_contains "table form accepted" "agent 'c'" "$T_OUT"
t_status "no agents at all" 1 bf_check_agent_tiers "$S/empty"

t_done
