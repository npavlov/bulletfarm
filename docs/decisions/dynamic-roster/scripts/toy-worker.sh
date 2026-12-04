#!/usr/bin/env bash
# toy-worker.sh — stands in for an agent session: claims routed work for one
# agent through the real claim protocol (gc hook --claim) and closes it.
# Usage: toy-worker.sh <agent>   (cwd = city). Exits when nothing is claimable.
# A workflow root (gc.kind=workflow) is never real work; being handed one is the
# gastownhall/gascity#6461 failure, so the worker refuses it loudly.
set -u
agent=${1:?usage: toy-worker.sh <agent>}
export BEADS_ACTOR=$agent GC_AGENT=$agent
field() { python3 -c 'import json,sys
d=json.load(sys.stdin); d=d[0] if isinstance(d,list) else d
print(d.get(sys.argv[1]) or "")' "$1"; }
while :; do
  out=$(gc hook --claim --json 2>/dev/null) || break
  id=$(printf '%s' "$out" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("bead_id") or "")')
  [ -n "$id" ] || break
  show=$(gc bd show "$id" --json 2>/dev/null)
  title=$(printf '%s' "$show" | field title)
  kind=$(printf '%s' "$show" | python3 -c 'import json,sys
d=json.load(sys.stdin); d=d[0] if isinstance(d,list) else d
print((d.get("metadata") or {}).get("gc.kind",""))')
  if [ "$kind" = workflow ]; then
    echo "$agent: REFUSED workflow root $id [$title] (gascity#6461)"; exit 9
  fi
  gc bd update "$id" --set-metadata gc.outcome=pass --set-metadata gc.work_outcome=shipped >/dev/null 2>&1
  gc bd close "$id" >/dev/null 2>&1
  unit=$(gc bd show "$(printf '%s' "$show" | python3 -c 'import json,sys
d=json.load(sys.stdin); d=d[0] if isinstance(d,list) else d
print((d.get("metadata") or {}).get("gc.root_bead_id",""))')" --json 2>/dev/null | python3 -c 'import json,sys
d=json.load(sys.stdin); d=d[0] if isinstance(d,list) else d
print((d.get("metadata") or {}).get("gc.drain_member_id",""))' 2>/dev/null)
  [ -n "$unit" ] && unit=" unit=$(gc bd show "$unit" --json 2>/dev/null | python3 -c 'import json,sys
d=json.load(sys.stdin); d=d[0] if isinstance(d,list) else d
print((d.get("metadata") or {}).get("bf.unit_id",""))')"
  echo "$agent: closed $id [$title]$unit"
done
