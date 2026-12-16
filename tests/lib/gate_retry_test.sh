# Contract: lib/gate-retry.rb waits out a short outage of the forge or the bead
# store inside a gate, and only there: the failed command is repeated, what the
# gate waits for is recorded while it waits, a failure a repeat cannot cure ends
# at once, and the waiting stays well inside gc's timeout of the check.
. "$(dirname "$0")/../helpers.sh"
t_scratch
city="$T_SCRATCH/city"; mkdir -p "$city"
wait_file="$city/.gc/bulletfarm/gate-waits/demo-1.json"
cat > "$T_SCRATCH/flaky" <<'FAKE'
#!/bin/bash
# flaky FAILURES MESSAGE: fails that many times, then answers.
n=$(($(cat "$FLAKY" 2>/dev/null || echo 0) + 1)); echo "$n" > "$FLAKY"
[ "$n" -gt 1 ] && cp -f "$WAIT" "$FLAKY.seen" 2>/dev/null
[ "$n" -gt "$1" ] || { echo "$2" >&2; exit 7; }
echo answered
FAKE
chmod +x "$T_SCRATCH/flaky"
export FLAKY="$T_SCRATCH/count" WAIT="$wait_file"
# gated TIMEOUT SERVICE FAILURES MESSAGE
gated() {
  rm -f "$FLAKY" "$FLAKY.seen"
  BF_GATE_PAUSE=0.1 ruby --disable-gems -e '
    require ARGV[0]
    GateRetry.start(ARGV[1], "demo-1", run: "demo-run", step: "integrate")
    GateRetry.name(run: "demo-run", step: "test", unit: "api")
    GateRetry.timeout = ARGV[2]
    begin
      print GateRetry.command(ARGV[3], *ARGV[4..-1])
      puts "tries #{GateRetry.tries}"
    rescue GateRetry::CommandFailed => e
      warn "gave up: #{e.message}"
      exit e.code
    ensure
      GateRetry.finish
    end' "$T_ROOT/lib/gate-retry.rb" "$city" "$1" "$2" "$T_SCRATCH/flaky" "$3" "$4"
}
t_status 'two failures are waited out' 0 gated 30m forge 2 'forge: HTTP 502 on GET https://user:secret@forge.invalid/x'
t_contains 'the answer is the command'"'"'s' 'answered' "$T_OUT"
t_contains 'both tries are counted' 'tries 2' "$T_OUT"
t_contains 'the gate output says it waited' 'gate: waited 0 s for the forge' "$T_OUT"
t_status 'what it waits for is recorded meanwhile' 0 jq -e '.run=="demo-run" and .step=="test" and .unit=="api" and .waiting.for=="forge" and
  (.waiting.reason|contains("HTTP 502")) and (.waiting.until|fromdateiso8601) - (.waiting.since|fromdateiso8601) == 600' "$FLAKY.seen"
t_not_contains 'without credentials' secret "$(cat "$FLAKY.seen")"
t_status 'the record ends with the gate' 1 test -e "$wait_file"
t_status 'a lasting outage ends inside the timeout' 7 gated 2s store 1000 'dial tcp: connection refused'
t_eq 'after several tries' yes "$([ "$(cat "$FLAKY")" -ge 2 ] && [ "$(cat "$FLAKY")" -le 8 ] && echo yes || cat "$FLAKY")"
once() { t_status "$1" 7 gated 30m "$2" 1000 "$3"; t_eq "$1: asked once" 1 "$(cat "$FLAKY")"; }
once 'a refused request is not repeated' forge 'HTTP 422 on POST repos/x/pulls: Validation Failed'
once 'nor a command bd refuses' store 'validation failed: invalid metadata key "a-b"'
rm -f "$FLAKY"
t_status 'outside a gate a command fails at once' 7 ruby --disable-gems "$T_ROOT/lib/gate-retry.rb" store "$T_SCRATCH/flaky" 1 'connection refused'
t_eq 'and is not repeated' 1 "$(cat "$FLAKY")"

# A gate that gc would cut off acts shortly before that.
watched() {
  ruby --disable-gems -e '
    require ARGV[0]
    GateRetry.start(ARGV[1], "demo-1", run: "demo-run", step: "lane")
    GateRetry.timeout = "1s"
    GateRetry.watch(-> { puts "stopped the rest" }) { sleep ARGV[2].to_f; puts "checked" }' "$T_ROOT/lib/gate-retry.rb" "$city" "$1"
}
t_status 'a gate that finishes in time' 0 watched 0
t_eq 'does nothing else' checked "$T_OUT"
t_status 'a gate that hangs' 1 watched 5
t_eq 'ends with its last act' 'stopped the rest' "$T_OUT"
t_done
