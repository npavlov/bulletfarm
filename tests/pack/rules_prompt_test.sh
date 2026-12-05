# All provider/role combinations receive the same assignment-scoped loader.
. "$(dirname "$0")/../helpers.sh"
t_scratch
rig="$T_SCRATCH/rig"
git init -q "$rig"
mkdir -p "$rig/area" "$rig/.cursor/rules"
printf '%s\n' 'Use the common convention.' > "$rig/AGENTS.md"
printf '%s\n' 'Use the local convention.' > "$rig/area/AGENTS.md"
printf '%s\n' '---' 'description: Build information' '---' 'Index body.' > "$rig/.cursor/rules/build.mdc"
git -C "$rig" add .

load_rules() { "$T_ROOT/lib/rules.sh" --prompt "$rig" implement area/new; }
prompt="$(load_rules)"
t_contains 'includes source and scope' 'Source "area/AGENTS.md" (["area/**"])' "$prompt"
t_contains 'shows the applicable index description' 'Build information' "$prompt"
t_not_contains 'index body stays out of prompt' 'Index body.' "$prompt"
# Multi-byte content exercises the byte cap, with later scoped rules retained.
ruby -e 'puts "é" * 17500' > "$rig/AGENTS.md"
load_rules > "$T_SCRATCH/prompt" || exit 1
length="$(wc -c < "$T_SCRATCH/prompt")"
t_eq 'bounded output including truncation warning' yes "$([ "$length" -le 32768 ] && echo yes)"
prompt="$(cat "$T_SCRATCH/prompt")"
t_contains 'oversize prompt warns' 'Warning:' "$prompt"
t_contains 'specific guidance survives truncation' 'Use the local convention.' "$prompt"
t_not_contains 'oversized rule omitted as one block' 'Source "AGENTS.md"' "$prompt"
t_eq 'deterministic rendering' "$prompt" "$(load_rules)"

if command -v gc >/dev/null 2>&1 && [ "${BF_TEST_GC:-1}" != 0 ]; then
  for provider in claude codex; do
    city="$T_SCRATCH/city-$provider"
    "$T_ROOT/city/create.sh" --render-only --city "$city" --rig-name demo --rig-path "$rig" --harness "$provider" >/dev/null || exit 1
    for dir in "$T_ROOT"/agents/*; do
      [ -f "$dir/agent.toml" ] || continue
      role="${dir##*/}"
      t_status "gc primes $role for $provider" 0 gc --city "$city" prime --strict "demo/bulletfarm.$role"
      if [ "$role" = unit-root ]; then
        t_not_contains "$provider parking target does not load a worker prompt" '--prompt WORKTREE AUDIENCE' "$T_OUT"
        continue
      fi
      case "$role" in
        backend|frontend|fullstack|security)
          t_contains "$provider $role receives the Hand receipt protocol" 'bulletfarm/implementer/v1' "$T_OUT" ;;
      esac
      t_contains "pack loader in $provider $role prompt" "$T_ROOT/lib/rules.sh" "$T_OUT"
      t_contains "post-claim rule selection in $provider $role prompt" '--prompt WORKTREE AUDIENCE' "$T_OUT"
    done
  done
fi
t_done
