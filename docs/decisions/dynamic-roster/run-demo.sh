#!/usr/bin/env bash
# run-demo.sh — build a throwaway city, dispatch example-spec.md's plan and a one-unit plan,
# drive both runs with script workers, and check what happened. No model runs.
#
#   run 1 "retry": the handlers unit fails its gate once, then passes.
#   run 2 "fail":  the storage unit fails every attempt.
#   run 3 "single": one Hand implements the whole feature, then integrate runs.
#
# Usage: run-demo.sh [city-dir]     (default /tmp/bf-roster-demo; it is wiped)
#
# Needs gc (tested on 1.5.1), bd, dolt, python3. The city is created with
# `gc init --no-start`, so it is never registered with the machine supervisor;
# the demo runs the control dispatcher loop itself and stops it, and the city's
# dolt server, on exit.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
city=${1:-/tmp/bf-roster-demo}
case "$city" in /tmp/*|/private/tmp/*) ;; *) echo "refusing to wipe $city (not under /tmp)" >&2; exit 2;; esac

control_pid=""
cleanup() {
  if [ -n "$control_pid" ]; then kill "$control_pid" 2>/dev/null || true; wait "$control_pid" 2>/dev/null || true; fi
  # The city's own dolt server (started by gc init) is matched by its config path.
  pkill -f "dolt sql-server --config $city/" 2>/dev/null || true
}
trap cleanup EXIT

rm -rf "$city"
gc init --template minimal --default-provider claude --skip-provider-readiness \
  --no-start --name rosterdemo "$city" >/dev/null
city=$(cd "$city" && pwd -P)
cd "$city"

# Pack: no always-on mayor; three toy agents; the two formulas; the scripts.
sed -i.bak '/^\[\[named_session\]\]/,$d' pack.toml && rm -f pack.toml.bak
rm -rf agents/mayor
cp -Rf "$here/agents/." agents/
cp -f "$here/formulas/"*.toml formulas/
mkdir -p assets/roster
cp -f "$here/scripts/"*.sh assets/roster/
cp -f "$here/example-spec.md" spec-retry.md
cp -f "$here/example-spec.md" spec-fail.md
cat > spec-single.md <<'SPEC'
# Feature: list stored notes

```roster
notes | Implement the whole notes feature |
```
SPEC
gc config show >/dev/null 2>&1 || { echo "config does not compile" >&2; gc config show; exit 1; }

# The control dispatcher normally runs as a managed session; run its loop here.
GC_SESSION_ID=demo GC_SESSION_NAME=demo-control \
  gc convoy control --serve --follow core.control-dispatcher >.gc/control.log 2>&1 &
control_pid=$!

status_of() { gc bd show "$1" --json 2>/dev/null | python3 -c 'import json,sys
d=json.load(sys.stdin); d=d[0] if isinstance(d,list) else d
m=d.get("metadata") or {}; print(d["status"], m.get("gc.outcome",""))'; }

fail=0
expect() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

# run <name> <unit> <metadata-key>: dispatch, mark one unit, work until done.
run() {
  name=$1
  echo "== run $name: dispatch"
  out=$(assets/roster/roster-dispatch.sh "spec-$name.md")
  echo "$out"
  convoy=$(printf '%s\n' "$out" | sed -n 's/^convoy=\([^ ]*\) root=.*/\1/p')
  root=$(printf '%s\n' "$out" | sed -n 's/^convoy=[^ ]* root=\([^ ]*\).*/\1/p')
  if [ "$#" -eq 3 ]; then
    unit_bead=$(printf '%s\n' "$out" | sed -n "s/^unit $2 = //p")
    gc bd update "$unit_bead" --set-metadata "$3=1" >/dev/null 2>&1
  fi
  : > ".gc/worker-$name.log"; : > .gc/roster-checks.log
  echo "== run $name: work"
  for _ in $(seq 1 40); do
    sleep 3
    assets/roster/toy-worker.sh hand | tee -a ".gc/worker-$name.log"
    assets/roster/toy-worker.sh architect | tee -a ".gc/worker-$name.log"
    case "$(status_of "$root")" in closed*) break;; esac
  done
  cp -f .gc/roster-checks.log ".gc/checks-$name.log"
  echo "== run $name: convoy (what a dashboard reads)"
  gc convoy status "$convoy" 2>/dev/null || true
  echo "== run $name: gates"
  cat ".gc/checks-$name.log"
  echo "== run $name: workflow root $root: $(status_of "$root")"
}
line_of() { grep -n "$1" "$2" | cut -d: -f1 | sed -n "${3}p"; }

run retry handlers bf.toy_fail_once
w=.gc/worker-retry.log; c=.gc/checks-retry.log
expect "retry: workflow closed with outcome pass" '[ "$(status_of "$root")" = "closed pass" ]'
expect "retry: handlers gate failed once, then passed" \
  'grep -q "unit=handlers .*attempt=1 -> fail" $c && grep -q "unit=handlers .*attempt=2 -> pass" $c'
expect "retry: storage finished before handlers started" \
  '[ "$(line_of unit=storage $w 1)" -lt "$(line_of unit=handlers $w 1)" ]'
expect "retry: convoy counts every unit closed" 'gc convoy status "$convoy" 2>/dev/null | grep -q "Progress: 3/3 closed"'
expect "retry: integrate ran last" 'tail -n 1 $w | grep -q "architect: closed .*Integrate"'

run fail storage bf.toy_fail_always
w=.gc/worker-fail.log; c=.gc/checks-fail.log
expect "fail: storage used all 3 attempts" 'grep -q "unit=storage .*attempt=3 -> fail" $c'
expect "fail: the run's verdict gate failed the workflow" '[ "$(status_of "$root")" = "closed fail" ]'
expect "fail: convoy shows the failed unit still open" 'gc convoy status "$convoy" 2>/dev/null | grep -q "Progress: 1/3 closed"'
# A known gap, asserted so it stays visible: a unit whose blocker FAILED is
# still handed to a hand, because a closed blocker unblocks it whatever its outcome.
expect "fail: (known gap) handlers still ran after storage failed" 'grep -q "unit=handlers" $w'

run single
w=.gc/worker-single.log
expect "single: workflow passed" '[ "$(status_of "$root")" = "closed pass" ]'
expect "single: convoy contained exactly one unit" 'gc convoy status "$convoy" 2>/dev/null | grep -q "Progress: 1/1 closed"'
expect "single: one Hand completed the whole unit" '[ "$(grep -c "hand: closed .*unit=notes" "$w")" = 1 ]'
expect "single: integrate ran after the unit" 'tail -n 1 "$w" | grep -q "architect: closed .*Integrate"'

expect "no worker was ever handed a workflow root" '! grep -q REFUSED .gc/worker-*.log'
expect "control dispatcher quarantined nothing" '! grep -q quarantined .gc/control.log'
[ "$fail" = 0 ] || { echo "== control.log"; tail -n 30 .gc/control.log; }
exit $fail
