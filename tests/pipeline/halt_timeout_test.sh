# Opt in to the real gc: a review step halted by a gate that gc cut off at its
# timeout gets no further attempt, whether the halt was written before the
# timeout or after gc attached the next attempt; nor does the step of a gate
# that stops itself shortly before the timeout. No agent and no supervisor
# runs; the test closes the attempts and runs gc's controls itself.
. "$(dirname "$0")/../helpers.sh"
if [ "${BF_TEST_PIPELINE_LIVE:-0}" != 1 ]; then t_done; fi
t_scratch
city="$T_SCRATCH/city"; rig="$T_SCRATCH/rig"; export GC_HOME="$T_SCRATCH/gc-home"
mkdir -p "$GC_HOME"; git init -qb main "$rig" || exit 1
"$T_ROOT/city/create.sh" --city "$city" --rig-name demo --rig-path "$rig" > "$T_SCRATCH/create.log" 2>&1 || { cat "$T_SCRATCH/create.log"; exit 1; }
trap 't_stop_city "$city" "$rig"; t_cleanup' EXIT
engine() { gc --city "$city" --rig demo "$@" 2>/dev/null; }
meta() { engine bd show "$1" --json | jq -r --arg key "$2" '.[0].metadata[$key] // "-"'; }
state() { engine bd show "$1" --json | jq -r '.[0].status'; }
attempts() { engine bd list --all --limit 0 --metadata-field "gc.logical_bead_id=$control" --json | jq -c '[.[]|select((.metadata["gc.kind"] // "")|IN("","task"))|{attempt:(.metadata["gc.attempt"]|tostring),status}]|sort_by(.attempt)'; }
gates="$city/.gc/bulletfarm/design-review-gates"; mkdir -p "$gates"
# start NAME DELAY-BEFORE-HALT [stops] — a review whose verifier outlives the
# timeout. With `stops` the gate watches its time (lib/gate-output.rb); without,
# it is one gc cuts off, as when the machine slept.
start() {
  local source cooked gate limit=20s
  gate="-r $T_ROOT/lib/gate-retry.rb -e 'GateRetry.start(ARGV[0], ENV[\"GC_BEAD_ID\"], run: \"demo-run\", step: \"review\"); system(*ARGV[1..-1]); exit 1' $city"
  # The halt has the last tenth of the time.
  if [ "${3:-}" = stops ]; then gate="$T_ROOT/lib/gate-output.rb $city demo design-reviewer demo-run"; limit=60s; fi
  cat > "$gates/$1.sh" <<GATE
#!/bin/bash
exec ruby --disable-gems $gate /bin/bash "$gates/$1-verify"
GATE
  cat > "$gates/$1-verify" <<GATE
#!/bin/bash
sleep $2
ruby --disable-gems "$T_ROOT/lib/gate-halt.rb" "$city" demo "\$GC_BEAD_ID" "Revise the design."
sleep 30
ruby --disable-gems "$T_ROOT/lib/gate-halt.rb" settle "$city" demo "\$GC_BEAD_ID" "Revise the design."
touch "$T_SCRATCH/$1-done"
GATE
  chmod +x "$gates/$1.sh"
  source="$(engine bd create "Review design $1" --silent)" || exit 1
  cooked="$(engine formula cook bulletfarm-design-review --attach "$source" --var reviewer=demo/bulletfarm.design-reviewer \
    --var run_id=demo-run --var "assignment=$source" --var "review_gate=$gates/$1.sh" --json)" || exit 1
  control="$(jq -er '.id_mapping["bulletfarm-design-review.review"]' <<< "$cooked")" || exit 1
  engine bd update "$control" --set-metadata gc.check_timeout=$limit >/dev/null || exit 1
  engine bd close "$(jq -er '.id_mapping["bulletfarm-design-review.review.iteration.1"]' <<< "$cooked")" >/dev/null || exit 1
}
# Run the control until gc closes it.
settle() {
  local i
  for ((i=0; i<60; i++)); do
    engine convoy control "$control" >/dev/null
    [ "$(state "$control")" != closed ] || return 0
    sleep 2
  done
  return 1
}

start early 0
t_status 'gc ends the step halted before the timeout' 0 settle
t_eq 'without another attempt' '[{"attempt":"1","status":"closed"}]' "$(attempts)"
t_eq 'as failed' fail "$(meta "$control" gc.outcome)"

start late 30
t_status 'gc ends the step halted after the timeout' 0 settle
t_eq 'the attempt gc had attached is closed, and no third follows' '[{"attempt":"1","status":"closed"},{"attempt":"2","status":"closed"}]' "$(attempts)"
t_eq 'as failed' fail "$(meta "$control" gc.outcome)"
for _ in $(seq 60); do [ ! -e "$T_SCRATCH/late-done" ] || break; sleep 1; done
t_status 'the late gate ends by itself' 0 test -e "$T_SCRATCH/late-done"

start slow 120 stops
t_status 'gc ends the step of a gate that ran out of time' 0 settle
t_eq 'without another attempt' '[{"attempt":"1","status":"closed"}]' "$(attempts)"
t_eq 'as failed' fail "$(meta "$control" gc.outcome)"
t_status 'its verifier was stopped' 1 test -e "$T_SCRATCH/slow-done"
t_done
