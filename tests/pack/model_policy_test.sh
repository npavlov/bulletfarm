# Read the same resolved config and compiled retry template consumed by gc.
. "$(dirname "$0")/../helpers.sh"
t_scratch
if ! command -v gc >/dev/null 2>&1; then
  printf '  skipped: gc unavailable\n'
  exit 0
fi
rig="$T_SCRATCH/rig"; city="$T_SCRATCH/city"
git init -q "$rig" || exit 1
"$T_ROOT/city/create.sh" --render-only --city "$city" --rig-name demo --rig-path "$rig" >/dev/null || exit 1
config() { gc --city "$city" config show --json 2>/dev/null; }
resolved="$(config)" || exit 1
tier() { printf '%s' "$resolved" | jq -er --arg role "$1" '[.config.Agents[] | select(.Dir=="demo" and .Name==$role) | .OptionDefaults.model] | if length==1 then first else error("missing or ambiguous role") end'; }
for entry in architect:strong implementer:cheap integrator:cheap solo:standard tester:standard scout:cheap review-triage:cheap reviewer-cheap:cheap reviewer:standard reviewer-strong:strong; do
  t_eq "default tier for ${entry%:*}" "${entry#*:}" "$(tier "${entry%:*}")"
done

cat >> "$city/city.toml" <<'PATCH'
[[patches.agent]]
dir = "demo"
name = "bulletfarm.implementer"
option_defaults = { model = "standard" }
PATCH
resolved="$(config)" || exit 1
t_eq 'city config sets the tier for the whole Hand role' standard "$(tier implementer)"
t_eq 'another role keeps its tier' strong "$(tier architect)"
t_done
