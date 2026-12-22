# Contract: city/create.sh — renders a city from the templates, validates its
# input, never overwrites a city, and (when gc is installed) produces a config
# gc accepts, with the pack's agents routed as <rig>/bulletfarm.<role>.
# Uses --render-only: no stores, no Dolt, no supervisor.
. "$(dirname "$0")/../helpers.sh"

t_scratch
S="$T_SCRATCH"
CREATE="$T_ROOT/city/create.sh"
mkdir -p "$S/rig" "$S/notgit"
git -C "$S/rig" init -q

create() { "$BASH" "$CREATE" "$@"; }

# Usage errors exit 2 and create nothing.
t_status "no arguments" 2 create
t_status "missing rig path" 2 create --city "$S/c0" --rig-name widget
t_status "bad rig name" 2 create --city "$S/c0" --rig-name 'wid get' --rig-path "$S/rig"
t_status "bad harness" 2 create --city "$S/c0" --rig-name widget --rig-path "$S/rig" --harness gemini
t_contains "lists harnesses" "claude codex" "$T_OUT"
t_status "rig is not git" 2 create --city "$S/c0" --rig-name widget --rig-path "$S/notgit"
t_status "same prefixes" 2 create --city "$S/c0" --rig-name widget --rig-path "$S/rig" --hq-prefix ww --rig-prefix ww
t_status "rig inside city" 2 create --city "$S" --rig-name widget --rig-path "$S/rig"
t_status "unknown flag" 2 create --frobnicate
t_eq "nothing created" "no" "$([ -e "$S/c0" ] && echo yes || echo no)"

# A city under a temporary directory is lost when the system empties it
# (bf-1rk.3.19): refused unless the operator insists. The tests' own scratch
# is one, which tests/helpers.sh accepts.
# No gc on PATH: were the city accepted, setup would stop before it creates one.
t_status "a temporary directory" 2 env BULLETFARM_ALLOW_TEMPORARY=0 PATH=/usr/bin:/bin "$BASH" "$CREATE" --city "$S/new/c0" --rig-name widget --rig-path "$S/rig"
t_contains "is named with the reason" "the city is under a temporary directory: $S/new/c0" "$T_OUT"
t_contains "and the way to insist" "--allow-temporary" "$T_OUT"
t_eq "and nothing is created" "no" "$([ -e "$S/new" ] && echo yes || echo no)"
t_status "TMPDIR counts" 2 env BULLETFARM_ALLOW_TEMPORARY= TMPDIR="$HOME/bf-no-such-tmp/" PATH=/usr/bin:/bin "$BASH" "$CREATE" --city "$HOME/bf-no-such-tmp/c0" --rig-name widget --rig-path "$S/rig"
t_status "--render-only makes no city to lose" 0 env BULLETFARM_ALLOW_TEMPORARY=0 "$BASH" "$CREATE" --render-only --city "$S/trial" --rig-name widget --rig-path "$S/rig"

# Render a codex city.
t_status "render" 0 create --render-only --city "$S/city" --rig-name Widget-Shop --rig-path "$S/rig" --harness codex
C="$S/city"
t_eq "no placeholder left" "" "$(grep -l '@BF_' "$C/city.toml" "$C/pack.toml" "$C/.gc/site.toml" 2>/dev/null)"
t_contains "default harness" 'provider = "codex"' "$(cat "$C/city.toml")"
t_contains "providers included" 'include = ["providers.toml"]' "$(cat "$C/city.toml")"
t_contains "rig declared" 'name = "Widget-Shop"' "$(cat "$C/city.toml")"
t_contains "rig prefix derived" 'prefix = "widget"' "$(cat "$C/city.toml")"
t_contains "pack imported by absolute path" "source = \"$T_ROOT\"" "$(cat "$C/pack.toml")"
t_contains "binding is bulletfarm" "[imports.bulletfarm]" "$(cat "$C/pack.toml")"
t_contains "rig bound on this machine" "path = \"$S/rig\"" "$(cat "$C/.gc/site.toml")"
t_contains "city prefix in site.toml" 'workspace_prefix = "hq"' "$(cat "$C/.gc/site.toml")"
t_contains "instruction files above the worktrees stay out of agents" "$C/worktrees/CLAUDE.md" "$(jq -r '.claudeMdExcludes[]' "$C/.claude/settings.json")"
t_eq "providers copied verbatim" "" "$(diff "$T_ROOT/city/providers.toml" "$C/providers.toml")"
t_contains "gitignore installed" "worktrees/" "$(cat "$C/.gitignore")"

# Never overwrite a city.
t_status "refuses an existing city" 2 create --render-only --city "$C" --rig-name widget --rig-path "$S/rig"
t_contains "says why" "refusing to overwrite" "$T_OUT"

# A rig name that would collide with the city prefix gets another prefix.
t_status "render hq rig" 0 create --render-only --city "$S/city2" --rig-name hq --rig-path "$S/rig"
t_contains "prefix differs from hq" 'prefix = "hqr"' "$(cat "$S/city2/city.toml")"

# gc accepts the rendered city. Skipped when gc is not installed.
if command -v gc >/dev/null 2>&1 && [ "${BF_TEST_GC:-1}" != 0 ]; then
  t_status "gc config show --validate" 0 gc config show --validate --city "$C"
  t_contains "gc says valid" "Config valid." "$T_OUT"
  t_status "gc config show" 0 gc config show --city "$C"
  show="$T_OUT"
  t_contains "architect is a rig agent" 'name = "architect"' "$show"
  t_contains "implementer is a rig agent" 'name = "implementer"' "$show"
  t_contains "tester is a rig agent" 'name = "tester"' "$show"
  t_contains "solo is a rig agent" 'name = "solo"' "$show"
  t_contains "integrator is a rig agent" 'name = "integrator"' "$show"
  t_contains "agents are stamped with the rig" 'dir = "Widget-Shop"' "$show"
  t_contains "tier flag rendered for codex" 'flag_args = ["--model", "gpt-5.6-luna", "-c", "model_reasoning_effort=medium"]' "$show"
  t_not_contains "no duplicate import of the pack" "rigs.imports" "$show"
  # What an idle city runs (bf-1rk.3.23): the pack's cleanup, which needs no
  # model, instead of gc's order that starts one. gc's own order is listed
  # only in a city with the bd pack, which --render-only leaves out.
  orders="$(gc --city "$C" order list 2>/dev/null)"
  t_contains "the pack's cleanup order runs a command" "dolt-cleanup         exec" "$orders"
  t_eq "gc's orders the city has no use for are skipped" \
    "cross-rig-deps dolt-health gate-sweep mol-dog-doctor mol-dog-stale-db nudge-mail-sweep order-tracking-sweep spawn-storm-detect" \
    "$(sed -n '/^\[orders\]/,/^\]/p' "$C/city.toml" | sed -n 's/^  "\(.*\)",$/\1/p' | sort | tr '\n' ' ' | sed 's/ $//')"
  t_status "commands discovered" 0 gc --city "$C" bulletfarm --help
  t_contains "preflight is a verb" "preflight" "$T_OUT"
else
  printf '  (gc not installed or BF_TEST_GC=0: skipping the gc checks)\n'
fi

t_done
