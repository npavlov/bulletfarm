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
# Strong plans and reviews, standard implements, cheap assists.
for entry in architect:strong design-reviewer:strong review-final:standard reviewer-strong:standard reviewer-security-strong:standard \
  backend:standard frontend:standard fullstack:standard security:standard implementer:standard \
  solo:standard tester:standard qa-planner:standard manual-qa:standard reviewer:standard reviewer-security:standard \
  integrator:cheap scout:cheap review-triage:cheap reviewer-cheap:cheap reviewer-security-cheap:cheap unit-root:cheap; do
  t_eq "default tier for ${entry%:*}" "${entry#*:}" "$(tier "${entry%:*}")"
done

# Effort follows the tier (owner decision: strong high, standard high, cheap
# medium); no role starts without one, and none overrides its tier by default.
. "$T_ROOT/lib/tiers.sh"
effort_of() { bf_role_table "$T_ROOT" "$city" demo "$resolved" | awk -F '\t' -v r="$1" '$1 == r { print $5 "/" $6 }'; }
for entry in architect:high review-final:high solo:high tester:high backend:high integrator:medium scout:medium review-triage:medium; do
  t_eq "default effort for ${entry%:*}" "${entry#*:}/" "$(effort_of "${entry%:*}")"
done
t_eq 'every role resolves a model and an effort' "" \
  "$(bf_role_table "$T_ROOT" "$city" demo "$resolved" | awk -F '\t' '$4 == "" || $5 == "" { print $1 }')"

cat >> "$city/city.toml" <<'PATCH'
[[patches.agent]]
dir = "demo"
name = "bulletfarm.implementer"
option_defaults = { model = "cheap" }

[[patches.agent]]
dir = "demo"
name = "bulletfarm.tester"
option_defaults = { effort = "low" }
PATCH
resolved="$(config)" || exit 1
t_eq 'city config sets the tier for the whole Hand role' cheap "$(tier implementer)"
t_eq 'another role keeps its tier' strong "$(tier architect)"
t_eq 'the moved Hand takes the cheap effort' medium/ "$(effort_of implementer)"
t_eq 'a city patch overrides one role effort' low/low "$(effort_of tester)"
t_eq 'the overridden role keeps its tier' standard "$(tier tester)"
t_eq 'another role keeps its effort' high/ "$(effort_of solo)"

# The scratch city's file store runs the native control loop without a
# controller daemon, durable bead server, or model session.
sed 's/provider = "bd"/provider = "file"/' "$city/city.toml" > "$city/city.next" && mv -f "$city/city.next" "$city/city.toml" || exit 1
# The control dispatcher comes from gc's core pack, as in a created city: gc
# finds no other when it routes the steps of a later attempt.
export GC_HOME="$T_SCRATCH/gc-home"; mkdir -p "$GC_HOME"
gc doctor --fix --check builtin-pack-imports --city "$city" >/dev/null 2>&1 || exit 1
mkdir -p "$city/.gc/bulletfarm/gates"
gate="$city/.gc/bulletfarm/gates/fail"
printf '#!/bin/bash\nexit 1\n' > "$gate"
chmod +x "$gate"
engine() { gc --city "$city" --rig demo "$@" 2>/dev/null; }
store="$city/.gc/beads.json"

check_retry() {
  local formula="$1" step="$2" role="$3" expected="$4" convoy recipe worker control target retry
  shift 4
  convoy="$(engine convoy create fixture --json | jq -er .convoy_id)" || return 1
  recipe="$(engine formula cook "$formula" --attach "$convoy" "$@" --json)" || return 1
  worker="$(jq -er --arg key "$formula.$step.iteration.1" '.id_mapping[$key]' <<< "$recipe")" || return 1
  control="$(jq -er --arg key "$formula.$step" '.id_mapping[$key]' <<< "$recipe")" || return 1
  target="$(jq -er --arg id "$worker" '.beads[] | select(.id==$id) | .metadata["gc.routed_to"]' "$store")" || return 1
  t_eq "$formula starts in the assigned pool" "demo/bulletfarm.$role" "$target"
  # Stand in only for the worker finishing its first attempt. The real gc
  # control command then runs the failing gate and creates the next attempt.
  jq --arg id "$worker" '(.beads[]|select(.id==$id)).status="closed"' "$store" > "$store.next" && mv -f "$store.next" "$store" || return 1
  t_status "$formula runs its native control step" 0 engine convoy control "$control"
  t_contains "$formula failed check triggers retry" "action=retry" "$T_OUT"
  retry="$(jq -cer --arg ctl "$control" '.beads[] | select(.metadata["gc.control_for"]==$ctl and .metadata["gc.attempt"]=="2") | .metadata' "$store")" || return 1
  t_eq "$formula retry claims the original pool" "$target" "$(jq -r '.["gc.routed_to"]' <<< "$retry")"
  t_eq "$formula retry has the original tier" "$expected" "$(tier "${target##*.}")"
  t_status "$formula retry does not inject a model override" 0 jq -e     '(has("opt_model") or has("gc.opt_model")) | not' <<< "$retry"
}
check_retry bulletfarm-unit implement implementer cheap --var implementer=demo/bulletfarm.implementer --var "unit_gate=$gate" || exit 1
plan_vars=(--var architect=demo/bulletfarm.architect --var run_id=demo-run --var assignment=demo-assignment --var "plan_gate=$gate"
  --var "clarify_gate=$gate" --var parking=demo/bulletfarm.unit-root)
check_retry bulletfarm-plan plan architect strong "${plan_vars[@]}" --var questions=assume || exit 1
# The clarify step runs in the Architect's own pool and tier.
check_retry bulletfarm-plan clarify architect strong "${plan_vars[@]}" --var questions=ask || exit 1
check_retry bulletfarm-design-review review design-reviewer strong --var reviewer=demo/bulletfarm.design-reviewer --var run_id=demo-run --var assignment=demo-review --var "review_gate=$gate" || exit 1
t_done
