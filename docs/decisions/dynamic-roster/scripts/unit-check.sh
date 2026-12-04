#!/usr/bin/env bash
# unit-check.sh — the toy gate of one unit (a [steps.check] script).
#
# The controller runs it after the hand closes an iteration, with GC_BEAD_ID set
# to that iteration bead. It walks iteration -> unit workflow root -> unit bead
# to find which unit it is judging, and fails attempt 1 of any unit whose bead
# carries bf.toy_fail_once=1, so the demo shows a per-unit retry, and every
# attempt of a unit carrying bf.toy_fail_always=1, to show an exhausted unit. A real gate
# would run the project profile's commands in the unit's worktree instead.
#
# On pass the gate also closes the unit bead, so the plan convoy's progress
# (gc convoy status) counts finished units. The gate is the one place that
# knows a unit is really done; the hand closing its step is not enough.
set -u
cd "$(dirname "$0")/../.." || exit 2          # <city>/assets/roster/ -> <city>
meta() { gc bd show "$1" --json 2>/dev/null | python3 -c '
import json,sys
d=json.load(sys.stdin); d=d[0] if isinstance(d,list) else d
print((d.get("metadata") or {}).get(sys.argv[1],""))' "$2"; }
it=${GC_BEAD_ID:?GC_BEAD_ID not set}
attempt=$(meta "$it" gc.attempt)
root=$(meta "$it" gc.root_bead_id)
unit_bead=$(meta "$root" gc.drain_member_id)
unit=$(meta "$unit_bead" bf.unit_id)
fail_once=$(meta "$unit_bead" bf.toy_fail_once)
fail_always=$(meta "$unit_bead" bf.toy_fail_always)
verdict=pass
if [ "$fail_once" = 1 ] && [ "${attempt:-1}" = 1 ]; then verdict=fail; fi
if [ "$fail_always" = 1 ]; then verdict=fail; fi
echo "$(date +%T) check unit=$unit iteration=$it attempt=$attempt -> $verdict" >> .gc/roster-checks.log
[ "$verdict" = pass ] || exit 1
gc bd update "$unit_bead" --set-metadata "bf.unit_attempts=$attempt" >/dev/null 2>&1
gc bd close "$unit_bead" --reason "unit gate passed on attempt $attempt" >/dev/null 2>&1 || true
