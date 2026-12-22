# Every script that runs bulletfarm-cc finds it through lib/cc-binary.sh, so
# an installed pack (tools/install.sh: the binary in <pack>/bin, no
# control-center/ checkout) works for gates, budget finish and the verbs, and
# a missing binary says how to fix it.
. "$(dirname "$0")/../helpers.sh"
t_scratch
s="$T_SCRATCH"; pack="$s/prefix/libexec/bulletfarm/current"; city="$s/city"
mkdir -p "$pack" "$s/tools" "$city/.gc/bulletfarm/budgets" "$s/rig"
for item in pack.toml bin lib commands agents; do cp -Rf "$T_ROOT/$item" "$pack/"; done
touch "$city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$s/rig" > "$city/.gc/site.toml"
# Tools the verbs need, but no bulletfarm-cc on PATH.
for tool in jq ruby; do ln -sf "$(command -v "$tool")" "$s/tools/$tool"; done
cat > "$pack/bin/bulletfarm-cc" <<'FAKE'
#!/bin/bash
printf '%s\n' "$*" >> "$(dirname "$0")/calls"
case "$1" in
  inspect) if [ "${!#}" = demo-run ]; then echo '{"run":{"id":"demo-run","title":"Inspect","status":"open"},"units":[]}'
    else echo '{"runs":[]}'; fi ;;
  agents) echo '{"agents":[]}' ;;
esac
FAKE
chmod +x "$pack/bin/bulletfarm-cc"
unset BULLETFARM_CC_BIN BULLETFARM_CC_DB BULLETFARM_CITY_DIR BULLETFARM_RIG GC_PACK_DIR GC_CITY GC_CITY_PATH
path="$s/tools:/usr/bin:/bin"
calls="$pack/bin/calls"
last() { tail -n 1 "$calls"; }
bf() { /usr/bin/env PATH="$path" "$pack/bin/bulletfarm" --city "$city" --rig demo "$@"; }

t_status 'show: finds the installed binary' 0 bf show demo-run --json
t_eq 'show: inspects the run' "inspect -city $city -rig demo -db  demo-run" "$(last)"
t_status 'status: finds the installed binary' 0 bf status --json
t_eq 'status: inspects the rig' "inspect -city $city -rig demo -db " "$(last)"
t_status 'agents: finds the installed binary' 0 bf agents list --json
t_eq 'agents: lists sessions' "agents -city $city -rig demo list" "$(last)"
t_status 'db: finds the installed binary' 0 bf db reset
t_eq 'db: runs the database command' "db --db $city/.bulletfarm/control-center.db reset" "$(last)"
t_status 'budget finish: finds the installed binary' 0 \
  /usr/bin/env PATH="$path" /bin/bash "$pack/lib/budget-finish.sh" "$city" demo run-1 step-1 pipeline
t_eq 'budget finish: finishes the step' "finish-budget-step $city demo run-1 step-1 pipeline" "$(last)"
t_eq 'gate install: pins the installed binary' "export BULLETFARM_CC_BIN=$pack/bin/bulletfarm-cc" \
  "$(PATH="$path" /bin/bash -c '. "$1/lib/cc-binary.sh"; bf_gate_env "$2"' env "$pack" "$city" | tail -n 1)"

# BULLETFARM_CC_BIN, when set, is the only binary used.
cp -f "$pack/bin/bulletfarm-cc" "$s/tools/chosen-cc"
: > "$calls"
t_status 'BULLETFARM_CC_BIN: used by the verbs' 0 /usr/bin/env BULLETFARM_CC_BIN="$s/tools/chosen-cc" PATH="$path" \
  "$pack/bin/bulletfarm" --city "$city" --rig demo agents list --json
t_eq 'BULLETFARM_CC_BIN: the installed copy is not called' '' "$(cat "$calls")"
t_status 'BULLETFARM_CC_BIN: an unusable one is not replaced' 2 /usr/bin/env BULLETFARM_CC_BIN="$s/missing" PATH="$path" \
  "$pack/bin/bulletfarm" --city "$city" --rig demo agents list --json
t_contains 'BULLETFARM_CC_BIN: the error names the setting' "BULLETFARM_CC_BIN=$s/missing is not an executable" "$T_OUT"

# No binary anywhere: each consumer stops with how to fix it.
rm -f "$pack/bin/bulletfarm-cc"
for verb in 'show demo-run' status 'agents list' 'db reset'; do
  set -- $verb
  t_status "$1: no binary cannot run" 2 bf "$@"
  t_contains "$1: says how to install it" 'install Bullet Farm (tools/install.sh)' "$T_OUT"
  t_contains "$1: says how to choose one" 'set BULLETFARM_CC_BIN' "$T_OUT"
done
t_status 'budget finish: no binary cannot run' 2 \
  /usr/bin/env PATH="$path" /bin/bash "$pack/lib/budget-finish.sh" "$city" demo run-1 step-1 pipeline
t_contains 'budget finish: says how to fix it' 'install Bullet Farm (tools/install.sh)' "$T_OUT"
t_done
