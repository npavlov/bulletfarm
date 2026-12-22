. "$(dirname "$0")/../helpers.sh"
t_scratch
mkdir -p "$T_SCRATCH/bin" "$T_SCRATCH/city"
touch "$T_SCRATCH/city/city.toml"
export BULLETFARM_CITY_DIR="$T_SCRATCH/city" BF_TEST_DIR="$T_SCRATCH"
cat > "$T_SCRATCH/bin/curl" <<'FAKE'
#!/bin/bash
output=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --output) output="$2"; shift 2 ;;
    --) shift; break ;;
    *) shift ;;
  esac
done
# The CLI first asks which city the service serves.
if [[ "${1:-}" == */api/v1/context ]]; then printf '{"cityPath":"%s"}' "$BULLETFARM_CITY_DIR" > "$output"; printf 200; exit 0; fi
printf '%s' "${1:-}" > "$BF_TEST_DIR/url"
if [[ "${1:-}" == *'group=role'* ]]; then
  printf '[{"key":"backend","label":"backend","track":"Pipeline","sessionOverhead":false,"tokens":6,"input":4,"output":2,"cacheRead":0,"cacheWrite":0,"costMicrousd":10,"unpriced":0},{"key":"backend","label":"backend","track":"Pipeline","sessionOverhead":true,"tokens":3,"input":3,"output":0,"cacheRead":0,"cacheWrite":0,"costMicrousd":null,"unpriced":1}]' > "$output"
  printf 200
  exit 0
fi
if [[ "${1:-}" == *'run=run-1'* ]]; then
  execution='{"runId":"run-1","formula":"build","title":"Example","startedAt":"","finishedAt":"","elapsedSeconds":60,"timingReason":"","timing":{"elapsedSeconds":60,"agentSeconds":30,"gateSeconds":10,"gcSeconds":15,"personSeconds":0,"unknownSeconds":5,"unknownReasons":["When the gate ended was not recorded."],"steps":[{"step":"solo","unit":"","round":1,"attempts":2,"outcome":"pass","startedAt":"","finishedAt":"","elapsedSeconds":60,"agentSeconds":30,"gateSeconds":10,"gcSeconds":15,"personSeconds":0,"unknownSeconds":5,"unknownReason":"When the gate ended was not recorded."}]},"handoffWaitSeconds":4,"unmeasuredHandoffs":0,"executionSeconds":50,"unmeasuredExecutions":0,"usage":{"observations":1,"tokens":106,"input":4,"output":2,"cacheRead":100,"cacheWrite":0,"costMicrousd":10,"unpriced":0},"agents":[{"attemptId":"attempt-1","formula":"bulletfarm-unit","sessionId":"s","unitId":"u","role":"backend","harness":"codex","provider":"codex","model":"cheap","effort":"medium","tier":"cheap","sessionOverhead":false,"telemetryStatus":"measured","claimedAt":"","closedAt":"","firstUsageAt":"","lastUsageAt":"","handoffWaitSeconds":4,"executionSeconds":50,"usage":{"observations":1,"tokens":106,"input":4,"output":2,"cacheRead":100,"cacheWrite":0,"costMicrousd":10,"unpriced":0}},{"attemptId":"attempt-1","formula":"bulletfarm-unit","sessionId":"s","unitId":"u","role":"backend","harness":"codex","provider":"codex","model":"cheap","tier":"cheap","sessionOverhead":true,"telemetryStatus":"measured","claimedAt":"","closedAt":"","firstUsageAt":"","lastUsageAt":"","handoffWaitSeconds":null,"executionSeconds":null,"usage":{"observations":1,"tokens":3,"input":3,"output":0,"cacheRead":0,"cacheWrite":0,"costMicrousd":0,"unpriced":0}}]}'
else
  execution=null
fi
summary='{"observations":1,"tokens":6,"input":4,"output":2,"cacheRead":0,"cacheWrite":0,"costMicrousd":10,"unpriced":0}'
printf '{"formulas":[{"formula":"build","runs":1,"measuredRuns":1,"missingTelemetryRuns":0,"elapsedSeconds":60,"unmeasuredElapsedRuns":0,"handoffWaitSeconds":4,"unmeasuredHandoffs":0,"executionSeconds":50,"unmeasuredExecutions":0,"executions":[{"runId":"run-1","title":"Example","startedAt":""}],"usage":%s}],"execution":%s,"unattributed":{"observations":0,"tokens":0,"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"costMicrousd":0,"unpriced":0},"handoffMethod":"Claim to first response"}' "$summary" "$execution" > "$output"
printf 200
FAKE
chmod +x "$T_SCRATCH/bin/curl"
export PATH="$T_SCRATCH/bin:$PATH"
bf="$T_ROOT/bin/bulletfarm"
t_status 'formula report JSON uses the shared API' 0 "$bf" tokens report --json
t_eq 'formula returned' build "$(jq -r '.formulas[0].formula' <<< "$T_OUT")"
t_eq 'overview endpoint' 'http://127.0.0.1:7788/api/v1/usage/report' "$(cat "$T_SCRATCH/url")"
t_status 'selected execution prints attempt reconciliation' 0 "$bf" tokens report run-1
t_contains 'attempt shown' attempt-1 "$T_OUT"
t_contains 'attempt formula shown' "attempt-1	bulletfarm-unit	backend" "$T_OUT"
t_contains 'model and effort shown' "backend	cheap	medium	u" "$T_OUT"
t_contains 'effort column' 'MODEL	EFFORT	UNIT' "$T_OUT"
t_contains 'unrecorded effort named' "backend (session overhead)	cheap	Not recorded	u" "$T_OUT"
t_contains 'claim to first response is named as that, not as the wait' 'FIRST RESPONSE S' "$T_OUT"
t_not_contains 'no handoff wait' 'HANDOFF WAIT' "$T_OUT"
t_contains 'new tokens apart from cache reads' "run-1	build	6	100	60" "$T_OUT"
t_contains 'parts of the time named' 'AGENT S	GATE S	WAITING FOR GC S	WAITING FOR A PERSON S	UNKNOWN S' "$T_OUT"
t_contains 'time of a step' "solo		1	2	pass	60	30	10	15	0	5" "$T_OUT"
t_contains 'time of the run' "Whole run					60	30	10	15	0	5" "$T_OUT"
t_contains 'missing fact named' 'Unknown: When the gate ended was not recorded.' "$T_OUT"
t_contains 'session overhead on its own line' "attempt-1	bulletfarm-unit	backend (session overhead)" "$T_OUT"
t_eq 'run encoded in endpoint' 'http://127.0.0.1:7788/api/v1/usage/report?run=run-1' "$(cat "$T_SCRATCH/url")"
t_status 'usage alias supports report JSON' 0 "$bf" usage report run-1 --json
t_eq 'attempt JSON returned' attempt-1 "$(jq -r '.execution.agents[0].attemptId' <<< "$T_OUT")"
t_status 'extra report operands rejected' 2 "$bf" tokens report run-1 extra
t_status 'role groups of a run' 0 "$bf" usage --group role --run run-1
t_contains 'claimed work line' "backend	backend	Pipeline" "$T_OUT"
t_contains 'session overhead line' "backend	backend (session overhead)	Pipeline" "$T_OUT"
t_status 'effort groups limited to one effort' 0 "$bf" usage --group effort --effort high --json
t_eq 'effort group and filter in the query' 'http://127.0.0.1:7788/api/v1/usage?group=effort&effort=high' "$(cat "$T_SCRATCH/url")"
t_status 'unrecorded effort filter' 0 "$bf" usage --group model --effort unrecorded --json
t_eq 'unrecorded filter in the query' 'http://127.0.0.1:7788/api/v1/usage?group=model&effort=unrecorded' "$(cat "$T_SCRATCH/url")"
t_status 'invalid effort rejected' 2 "$bf" usage --effort 'High one'
t_status 'unknown grouping rejected' 2 "$bf" usage --group tier
t_done
