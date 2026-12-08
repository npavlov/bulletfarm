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
if [ -e "$BF_GATE_FIXTURE/offline" ] && [ "$6" = create ]; then exit 1; fi
exec "$BF_GATE_FAKE" "$@"
FAKE
chmod +x "$GC_BIN"
capture() { ruby --disable-gems "$T_ROOT/lib/gate-output.rb" "$city" demo implementer demo-run "$@"; }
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

export GC_BEAD_ID=demo-next
jq '.["demo-next"]={"id":"demo-next","metadata":{"gc.root_bead_id":"demo-workflow","gc.step_id":"implement","gc.attempt":3}}' "$BF_FIXTURE_DB" > "$T_SCRATCH/next"
mv -f "$T_SCRATCH/next" "$BF_FIXTURE_DB"
touch "$T_SCRATCH/offline"
command=(/bin/bash -c 'echo ran >> "$BF_GATE_FIXTURE/calls"; echo failure >&2; exit 1')
t_status 'record write outage requests infrastructure retry' 75 capture "${command[@]}"
rm -f "$T_SCRATCH/offline"
t_status 'replays failed attempt after store recovers' 1 capture "${command[@]}"
t_eq 'delivery retry never re-executes the project command' ran "$(cat "$T_SCRATCH/calls")"
t_status 'earlier attempt retained independently' 0 jq -e 'length==4 and (."demo-next-gate".metadata |
  .["bf.gate_stderr"]=="failure\n" and .["bf.gate_attempt"]==3)' "$BF_FIXTURE_DB"

# A verifier that halts the step marks its attempt a hard failure. gc decides
# from the attempt it read before the gate ran, so the wrapper asks for a
# re-read (75); the evidence keeps the verifier's own exit code.
export GC_BEAD_ID=demo-halt
jq '.["demo-halt"]={"id":"demo-halt","metadata":{"gc.root_bead_id":"demo-workflow","gc.step_id":"integrate","gc.attempt":1}}' "$BF_FIXTURE_DB" > "$T_SCRATCH/next"
mv -f "$T_SCRATCH/next" "$BF_FIXTURE_DB"
halt=(/bin/bash -c '"$GC_BIN" --city c --rig demo bd update "$GC_BEAD_ID" --set-metadata gc.outcome=fail \
  --set-metadata gc.failure_class=hard --set-metadata bf.gate_halted=true; echo "set rig.demo.repository" >&2; exit 1')
t_status 'halted verifier requests a re-read' 75 capture "${halt[@]}"
t_status 'evidence keeps the verifier exit' 0 jq -e '."demo-halt-gate".metadata |
  .["bf.gate_exit"]==1 and (.["bf.gate_stderr"]|contains("rig.demo.repository"))' "$BF_FIXTURE_DB"
export GC_BEAD_ID=demo-hard
jq '.["demo-hard"]={"id":"demo-hard","metadata":{"gc.root_bead_id":"demo-workflow","gc.step_id":"integrate","gc.attempt":1,
  "gc.outcome":"fail","gc.failure_class":"hard"}}' "$BF_FIXTURE_DB" > "$T_SCRATCH/next"
mv -f "$T_SCRATCH/next" "$BF_FIXTURE_DB"
t_status 'other hard marks keep the verdict' 1 capture /bin/bash -c 'exit 1'
t_done
