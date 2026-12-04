#!/usr/bin/env bash
# units-verdict.sh — gate of the integrate step: the run passes only if every
# unit passed. Without it a run whose units failed still finishes "pass",
# because workflow-finalize only aggregates the graph's sinks (integrate), and
# the drain's own failed outcome does not block integrate from running.
set -u
cd "$(dirname "$0")/../.." || exit 2
root=$(gc bd show "${GC_BEAD_ID:?}" --json 2>/dev/null | python3 -c 'import json,sys
d=json.load(sys.stdin); d=d[0] if isinstance(d,list) else d
print((d.get("metadata") or {}).get("gc.root_bead_id",""))')
outcome=$(gc bd list --all --limit 0 --json --metadata-field "gc.root_bead_id=$root" \
  --metadata-field gc.kind=drain 2>/dev/null | python3 -c 'import json,sys
rows=json.load(sys.stdin)
print(",".join(sorted({(b.get("metadata") or {}).get("gc.outcome","none") for b in rows})) or "none")')
echo "$(date +%T) verdict root=$root units=$outcome" >> .gc/roster-checks.log
[ "$outcome" = pass ]
