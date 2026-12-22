# Contract: a step a gate halted gets no further attempt, also when gc cut the
# gate off at its timeout. gc kills only the process it started, so the halt is
# then written by a verifier gc no longer waits for, while gc attaches the next
# attempt (gc 1.5.3; tests/pipeline/halt_timeout_test.sh runs the real one).
. "$(dirname "$0")/../helpers.sh"
t_scratch
export BF_FIXTURE_DB="$T_SCRATCH/db" GC_BIN="$T_SCRATCH/gc" BF_FIXTURE_ENGINE="$T_ROOT/tests/fixtures/pipeline/gc"
# gc beside the gate: it attaches attempt 2 late, on the third read of the
# control, and closes the control once every attempt is closed.
cat > "$GC_BIN" <<'FAKE'
#!/bin/bash
if [ "$6 $7" = 'show control' ]; then
  echo read >> "$BF_FIXTURE_DB.reads"
  if [ "$(wc -l < "$BF_FIXTURE_DB.reads")" -eq 3 ]; then
    edit='.["second"]={id:"second",status:"open",metadata:{"gc.kind":"task","gc.attempt":"2","gc.logical_bead_id":"control"}}
      | .["second-scope"]={id:"second-scope",status:"open",metadata:{"gc.kind":"scope-check","gc.attempt":"2","gc.logical_bead_id":"control"}}'
  else edit='if .second.status=="closed" then .control.status="closed" else . end'; fi
  jq "$edit" "$BF_FIXTURE_DB" > "$BF_FIXTURE_DB.next" && mv -f "$BF_FIXTURE_DB.next" "$BF_FIXTURE_DB"
fi
exec "$BF_FIXTURE_ENGINE" "$@"
FAKE
chmod +x "$GC_BIN"
seed() {
  rm -f "$BF_FIXTURE_DB.reads"
  echo '{"first":{"id":"first","status":"closed","metadata":{"gc.attempt":"1","gc.logical_bead_id":"control"}},
    "control":{"id":"control","status":"open","metadata":{"gc.max_attempts":"3","gc.control_epoch":"1"}}}' > "$BF_FIXTURE_DB"
}
meta() { jq -r --arg id "$1" --arg key "$2" '.[$id].metadata[$key] // "-"' "$BF_FIXTURE_DB"; }
state() { jq -r --arg id "$1" '.[$id].status // "-"' "$BF_FIXTURE_DB"; }
# halt PID — as a verifier of the gate that ran, or still runs, as PID.
halt() {
  BF_GATE_STARTED="$(date +%s)" BF_GATE_TIMEOUT=300 BF_GATE_WAIT="$T_SCRATCH/wait.json" BF_GATE_PID="$1" BF_GATE_PAUSE=0.05 BF_HALT_SETTLE=20 \
    ruby --disable-gems "$T_ROOT/lib/gate-halt.rb" "$T_SCRATCH" demo first 'The design needs a revision.'
}
sleep 0 & gone=$!; wait "$gone"

seed
t_status 'halt from a gate gc has cut off' 0 halt "$gone"
t_eq 'the bound is this attempt and the fence moved' 1/2 "$(meta control gc.max_attempts)/$(meta control gc.control_epoch)"
t_eq 'the attempt gc attached meanwhile is closed' closed/fail/hard/true \
  "$(state second)/$(meta second gc.outcome)/$(meta second gc.failure_class)/$(meta second bf.gate_halted)"
t_eq 'with the reason' 'The design needs a revision.' "$(meta second gc.failure_reason)"
t_eq 'gc settles the rest of the attempt itself' open "$(state second-scope)"
t_eq 'the halt ends with the step' closed "$(state control)"

seed
t_status 'halt from a gate gc still waits for' 0 halt $$
t_eq 'lowers the bound' 1 "$(meta control gc.max_attempts)"
t_eq 'and waits for nothing' 1 "$(wc -l < "$BF_FIXTURE_DB.reads" | tr -d ' ')"

# The verifier learns the process from the gate that started it.
t_status 'a gate names its own process' 0 ruby --disable-gems -e '
  require ARGV[0]
  GateRetry.start(ARGV[1], "first", run: "demo", step: "review")
  exit(ENV["BF_GATE_PID"].to_i == Process.pid && !GateRetry.cut_off? ? 0 : 1)' "$T_ROOT/lib/gate-retry.rb" "$T_SCRATCH"
t_done
