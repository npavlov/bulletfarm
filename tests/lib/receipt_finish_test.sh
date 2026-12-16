# A blocked receipt stops its step at once: receipt.sh marks the attempt a hard
# failure before closing it, so gc starts no further attempt.
. "$(dirname "$0")/../helpers.sh"
t_scratch
export BF_FIXTURE_DIR="$T_SCRATCH" GC_BIN="$T_SCRATCH/gc" BULLETFARM_CC_BIN="$T_SCRATCH/checker"
cat > "$GC_BIN" <<'FAKE'
#!/bin/bash
[ "$1" = --city ] && [ "$3" = --rig ] && [ "$4" = demo ] && [ "$5" = bd ] || exit 1
shift 5
case "$1" in
  show) cat "$BF_FIXTURE_DIR/$2.json" ;;
  list) jq -s . "$BF_FIXTURE_DIR/unit.json" ;;
  update|close) printf '%s\n' "$*" >> "$BF_FIXTURE_DIR/writes" ;;
  *) exit 1 ;;
esac
FAKE
# Exit 3 is bulletfarm-cc's answer for a valid receipt that says blocked.
cat > "$BULLETFARM_CC_BIN" <<'CHECKER'
#!/bin/bash
[ "$1" = check-receipt ] || exit 1
[ "$(jq -r .status "$3")" = done ] || exit 3
CHECKER
chmod +x "$GC_BIN" "$BULLETFARM_CC_BIN"
receipt() {
  jq -n --arg status "$1" '{run_id:"run-1",bead_id:"step-1",attempt:1,status:$status,blocked_reason:"The export drops a row."}' > "$T_SCRATCH/receipt.json"
  : > "$T_SCRATCH/writes"
}
finish() { /bin/bash "$T_ROOT/lib/receipt.sh" finish "$T_SCRATCH" demo tester "$T_SCRATCH/receipt.json" run-1 step-1 1; }
echo '[{"id":"step-1","metadata":{"gc.root_bead_id":"root"}}]' > "$T_SCRATCH/step-1.json"

echo '[{"id":"root","metadata":{}}]' > "$T_SCRATCH/root.json"
receipt blocked
t_status 'a blocked Tester of a direct run finishes' 0 finish
writes="$(cat "$T_SCRATCH/writes")"
t_contains 'the attempt is a hard failure' 'update step-1 --set-metadata gc.failure_class=hard' "$writes"
t_contains 'the reason is recorded' 'gc.failure_reason=The export drops a row.' "$writes"
t_eq 'the step is closed after it is marked' 'close step-1' "$(tail -n 1 "$T_SCRATCH/writes")"

echo '[{"id":"root","metadata":{"gc.drain_member_id":"unit"}}]' > "$T_SCRATCH/root.json"
echo '{"id":"unit","metadata":{"bf.unit_id":"export","bf.unit_paths":"[]","bf.run_id":"run-1"}}' > "$T_SCRATCH/unit.json"
receipt blocked
t_status 'a blocked Tester of a unit finishes' 0 finish
writes="$(cat "$T_SCRATCH/writes")"
t_contains 'the unit is recorded as failed' 'update unit --set-metadata bf.phase=failed' "$writes"
t_contains 'the run names the blocked unit' 'bf.blocked_unit=export' "$writes"
t_contains 'the unit attempt is a hard failure' 'gc.failure_class=hard' "$writes"

receipt 'done'
t_status 'a passing Tester finishes' 0 finish
t_eq 'a passing attempt is only closed' 'close step-1' "$(cat "$T_SCRATCH/writes")"
t_done
