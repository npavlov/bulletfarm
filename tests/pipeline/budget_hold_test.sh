# A finished assignment remains pending in native gc until the operator raises its limit.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then t_done; fi
t_scratch
city="$T_SCRATCH/city"; rig="$T_SCRATCH/rig"; svc=""
export GC_HOME="$T_SCRATCH/gc-home"
mkdir -p "$rig" "$GC_HOME"; git init -q "$rig" || exit 1
"$T_ROOT/city/create.sh" --city "$city" --rig-name demo --rig-path "$rig" > "$T_SCRATCH/create.log" 2>&1 || { cat "$T_SCRATCH/create.log"; exit 1; }
stop_city() {
  if [ -n "$svc" ]; then kill "$svc" 2>/dev/null || true; wait "$svc" 2>/dev/null || true; fi
  gc stop "$city" >/dev/null 2>&1 || true
  t_cleanup
}
trap stop_city EXIT
export BULLETFARM_CC_BIN="$T_SCRATCH/bulletfarm-cc"
(cd "$T_ROOT/control-center" && go build -o "$BULLETFARM_CC_BIN" ./cmd/bulletfarm-cc) || exit 1
port="$(ruby --disable-gems -rsocket -e 'TCPServer.open("127.0.0.1",0){|s|puts s.addr[1]}')"
export BULLETFARM_API_URL="http://127.0.0.1:$port"
db="$T_SCRATCH/custom.db"
"$BULLETFARM_CC_BIN" serve -city "$city" -rig demo -listen "127.0.0.1:$port" -db "$db" > "$T_SCRATCH/cc.log" 2>&1 & svc=$!
for ((n=0;n<60;n++)); do curl --silent --fail "$BULLETFARM_API_URL/api/v1/budgets" >/dev/null && break; sleep 1; done
engine() { gc --city "$city" --rig demo "$@"; }
bf() { "$T_ROOT/bin/bulletfarm" "$@"; }
gate="$city/.gc/validated-budget-step"
printf '#!/bin/bash\nprintf "validated\\n" >> %q\n' "$T_SCRATCH/gate.log" > "$gate"; chmod +x "$gate"
convoy="$(engine bd create "Budget fixture" --type convoy --silent)" || exit 1
cooked="$(engine formula cook bulletfarm-unit --attach "$convoy" --var implementer=demo/bulletfarm.implementer --var "unit_gate=$gate" --json)" || { printf '%s\n' "$cooked"; exit 1; }
worker="$(jq -er '.id_mapping["bulletfarm-unit.implement.iteration.1"]' <<< "$cooked")" || exit 1
control="$(jq -er '.id_mapping["bulletfarm-unit.implement"]' <<< "$cooked")" || exit 1
sqlite3 "$db" "INSERT INTO token_usage(session_id,source_ref,run_id,role,model,input_tokens,occurred_at) VALUES('fixture','response','$convoy','implementer','example',10,datetime('now'));" || exit 1
t_status 'set a limit equal to recorded use' 0 bf budget set run 10 "$convoy" --json
t_status 'finish retains the completed worker at its boundary' 0 /bin/bash "$T_ROOT/lib/budget-finish.sh" "$city" demo "$convoy" "$worker" pipeline
state() { engine bd show "$worker" --json | jq -r '.[0].status'; }
t_eq 'the worker is durably deferred' deferred "$(state)"
engine convoy control "$control" >/dev/null 2>&1 || true
t_status 'the real native check has not run' 1 test -f "$T_SCRATCH/gate.log"
t_status 'raise limit through the operator CLI' 0 bf budget set run 11 "$convoy" --json
for ((n=0;n<45;n++)); do [ "$(state)" != closed ] || break; sleep 1; done
t_eq 'the original completed worker is released' closed "$(state)"
t_status 'native gc validates the same attempt' 0 engine convoy control "$control"
t_eq 'gate ran exactly once' validated "$(cat "$T_SCRATCH/gate.log" 2>/dev/null)"
t_done
