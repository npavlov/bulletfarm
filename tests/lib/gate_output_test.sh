. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"
mkdir -p "$city"
export BF_FIXTURE_DB="$T_SCRATCH/db" GC_BEAD_ID=demo-iteration GC_BIN="$T_SCRATCH/gc"
cat > "$BF_FIXTURE_DB" <<'JSON'
{"demo-iteration":{"id":"demo-iteration","metadata":{"gc.root_bead_id":"demo-workflow","gc.step_id":"implement","gc.attempt":"2"}}}
JSON
export BF_GATE_FIXTURE="$T_SCRATCH" BF_GATE_FAKE="$T_ROOT/tests/fixtures/pipeline/gc"
cat > "$GC_BIN" <<'FAKE'
#!/bin/bash
if [ -e "$BF_GATE_FIXTURE/offline" ] && [ "$6" = create ]; then echo 'connection refused' >&2; exit 1; fi
exec "$BF_GATE_FAKE" "$@"
FAKE
chmod +x "$GC_BIN"
capture() { BF_GATE_PAUSE="${BF_TEST_PAUSE:-5}" ruby --disable-gems "$T_ROOT/lib/gate-output.rb" "$city" demo implementer demo-run "$@"; }
t_status 'large simultaneous output, failed check' 1 capture ruby -e '
  STDOUT.binmode; STDERR.binmode
  Threads = [STDOUT, STDERR].map { |io| Thread.new { io.write("first\n" + ("x"*300000) + "\x00\xfflast\n".b) } }
  Threads.each(&:join); exit 1'
jq -r '."demo-iteration-gate".metadata["bf.gate_stdout"]' "$BF_FIXTURE_DB" > "$T_SCRATCH/stdout"
t_contains 'saved opening' 'first' "$(cat "$T_SCRATCH/stdout")"
t_contains 'saved tail and safe text' '??last' "$(cat "$T_SCRATCH/stdout")"
t_status 'bounded streams and attributed non-work bead' 0 jq -e '
  ."demo-iteration-gate" | .status=="closed" and (.metadata |
    .["bf.kind"]=="gate_attempt" and .["bf.run_id"]=="demo-run" and .["bf.gate_root"]=="demo-workflow" and
    .["bf.gate_attempt"]==2 and .["bf.gate_exit"]==1 and .["bf.gate_truncated"] and
    ((.["bf.gate_stderr"]|length)<8300) and .["bf.gate_stdout"]==.["bf.gate_stderr"])' "$BF_FIXTURE_DB"
t_status 'infrastructure exit retains category' 75 capture /bin/bash -c 'echo temporarily-unavailable >&2; exit 75'
t_status 'infrastructure retry can succeed on same attempt' 0 capture /bin/bash -c 'echo success'
t_status 'one attempt with latest output and retry count' 0 jq -e 'length==2 and (."demo-iteration-gate".metadata |
  .["bf.gate_infra_retries"]==1 and .["bf.gate_stdout"]=="success\n" and .["bf.gate_truncated"]==false)' "$BF_FIXTURE_DB"
times="$city/.gc/bulletfarm/gate-times/demo-iteration.log"
t_eq 'every run of the gate records its start and its end' 'start end start end start end' "$(cut -d' ' -f1 "$times" | tr '\n' ' ' | sed 's/ $//')"
t_status 'as UTC times' 0 bash -c '! grep -Ev "^(start|end) [0-9]{4}(-[0-9]{2}){2}T[0-9:.]+Z$" "$1"' _ "$times"

export GC_BEAD_ID=demo-next
jq '.["demo-next"]={"id":"demo-next","metadata":{"gc.root_bead_id":"demo-workflow","gc.step_id":"implement","gc.attempt":3}}' "$BF_FIXTURE_DB" > "$T_SCRATCH/next"
mv -f "$T_SCRATCH/next" "$BF_FIXTURE_DB"
touch "$T_SCRATCH/offline"
command=(/bin/bash -c 'echo ran >> "$BF_GATE_FIXTURE/calls"; echo failure >&2; exit 1')
BF_TEST_PAUSE=1000
t_status 'a store that stays away leaves the result to deliver' 75 capture "${command[@]}"
BF_TEST_PAUSE=
rm -f "$T_SCRATCH/offline"
t_status 'replays failed attempt after store recovers' 1 capture "${command[@]}"
t_eq 'delivery retry never re-executes the project command' ran "$(cat "$T_SCRATCH/calls")"
t_status 'earlier attempt retained independently' 0 jq -e 'length==4 and (."demo-next-gate".metadata |
  .["bf.gate_stderr"]=="failure\n" and .["bf.gate_attempt"]==3)' "$BF_FIXTURE_DB"

# The store back in time: the record is written, and the attempt is not lost.
export GC_BEAD_ID=demo-back
jq '.["demo-back"]={"id":"demo-back","metadata":{"gc.root_bead_id":"demo-workflow","gc.step_id":"implement","gc.attempt":1}}' "$BF_FIXTURE_DB" > "$T_SCRATCH/next"
mv -f "$T_SCRATCH/next" "$BF_FIXTURE_DB"
touch "$T_SCRATCH/offline"
( for _ in $(seq 200); do ls "$city"/.gc/bulletfarm/gate-waits/*.json >/dev/null 2>&1 && break; sleep 0.05; done; rm -f "$T_SCRATCH/offline" ) &
BF_TEST_PAUSE=0.2
t_status 'a short store outage does not change the verdict' 0 capture /bin/bash -c 'env | grep ^BF_GATE_STARTED= >/dev/null && echo fine'
BF_TEST_PAUSE=
wait
t_eq 'and the record is there' 0 "$(jq -r '."demo-back-gate".metadata["bf.gate_exit"]' "$BF_FIXTURE_DB")"

# A verifier that halts the step (lib/gate-halt.rb) lowered its bound itself;
# gc reads no more from the exit code than that the check did not pass.
export GC_BEAD_ID=demo-halt
jq '.["demo-halt"]={"id":"demo-halt","metadata":{"gc.root_bead_id":"demo-workflow","gc.step_id":"integrate","gc.attempt":1}}' "$BF_FIXTURE_DB" > "$T_SCRATCH/next"
mv -f "$T_SCRATCH/next" "$BF_FIXTURE_DB"
halt=(/bin/bash -c '"$GC_BIN" --city c --rig demo bd update "$GC_BEAD_ID" --set-metadata gc.outcome=fail \
  --set-metadata gc.failure_class=hard --set-metadata bf.gate_halted=true; echo "set rig.demo.repository" >&2; exit 1')
t_status 'halted verifier keeps its exit' 1 capture "${halt[@]}"
t_status 'evidence keeps the verifier exit' 0 jq -e '."demo-halt-gate".metadata |
  .["bf.gate_exit"]==1 and (.["bf.gate_stderr"]|contains("rig.demo.repository"))' "$BF_FIXTURE_DB"
export GC_BEAD_ID=demo-hard
jq '.["demo-hard"]={"id":"demo-hard","metadata":{"gc.root_bead_id":"demo-workflow","gc.step_id":"integrate","gc.attempt":1,
  "gc.outcome":"fail","gc.failure_class":"hard"}}' "$BF_FIXTURE_DB" > "$T_SCRATCH/next"
mv -f "$T_SCRATCH/next" "$BF_FIXTURE_DB"
t_status 'other hard marks keep the verdict' 1 capture /bin/bash -c 'exit 1'

# gc would cut a gate off at its step's timeout and start the next attempt. The
# gate stops its verifier before that, with everything it started, and halts
# the step for a person.
slow() { # ID ROOT — an attempt whose check has six seconds
  export GC_BEAD_ID="$1"
  jq --arg id "$1" --arg root "$2" '.[$id]={id:$id,status:"closed",metadata:{"gc.root_bead_id":$root,"gc.step_id":"implement","gc.attempt":"1","gc.logical_bead_id":"\($id)-control"}}
    | .["\($id)-control"]={id:"\($id)-control",status:"open",metadata:{"gc.max_attempts":"3","gc.control_epoch":"4","gc.check_timeout":"6s"}}' "$BF_FIXTURE_DB" > "$T_SCRATCH/next"
  mv -f "$T_SCRATCH/next" "$BF_FIXTURE_DB"
}
hangs=(/bin/bash -c 'echo begun; echo "$$" > "$BF_GATE_FIXTURE/verifier"; sleep 60 & echo "$!" > "$BF_GATE_FIXTURE/child"; wait')
running() { kill -0 "$(cat "$T_SCRATCH/$1")" 2>/dev/null && echo yes || echo no; }
field() { jq -r --arg id "$1" --arg key "$2" '.[$id].metadata[$key] | tostring' "$BF_FIXTURE_DB"; }
slow demo-slow demo-workflow
t_status 'a gate whose time runs out' 1 capture "${hangs[@]}"
t_eq 'starts no further attempt' 1/5 "$(field demo-slow-control gc.max_attempts)/$(field demo-slow-control gc.control_epoch)"
t_eq 'its attempt is halted' fail/hard/true "$(field demo-slow gc.outcome)/$(field demo-slow gc.failure_class)/$(field demo-slow bf.gate_halted)"
t_contains 'with a reason and the way on' 'The gate was not done in the 6s Gas City gives it, so it was stopped. Nothing was refused. Continue the run with bulletfarm resume demo-run' \
  "$(field demo-slow gc.failure_reason)"
t_eq 'the record keeps what the verifier said' begun/1 "$(field demo-slow-gate bf.gate_stdout)/$(field demo-slow-gate bf.gate_exit)"
t_contains 'and why it ended' 'gate: The gate was not done' "$(field demo-slow-gate bf.gate_stderr)"
t_eq 'nothing of the verifier is left' no/no "$(running verifier)/$(running child)"
t_eq 'the gate noted its own end' 'start end' "$(cut -d' ' -f1 "$city/.gc/bulletfarm/gate-times/demo-slow.log" | tr '\n' ' ' | sed 's/ $//')"

# A unit's gate also gives the unit up, so that resume offers to continue it.
jq '.["demo-run"]={id:"demo-run",metadata:{}} | .["unit-flow"]={id:"unit-flow",metadata:{"gc.drain_member_id":"demo-unit"}}
  | .["demo-unit"]={id:"demo-unit",metadata:{"bf.run_id":"demo-run","bf.unit_id":"api","bf.unit_paths":"[]","bf.unit_needs":"[]"}}' "$BF_FIXTURE_DB" > "$T_SCRATCH/next"
mv -f "$T_SCRATCH/next" "$BF_FIXTURE_DB"
slow demo-unit-1 unit-flow
t_status 'a unit gate whose time runs out' 1 ruby --disable-gems "$T_ROOT/lib/gate-output.rb" "$city" demo implementer --unit "${hangs[@]}"
t_eq 'fails the unit and blocks the run' failed/blocked/api "$(field demo-unit bf.phase)/$(field demo-run bf.phase)/$(field demo-run bf.blocked_unit)"
t_contains 'with the same reason' 'was not done in the 6s' "$(field demo-run bf.blocked_reason)"
t_done
