#!/usr/bin/env bash
# roster-dispatch.sh — turn the plan section of a spec into executable work.
#
# Usage: roster-dispatch.sh <spec-file>        (run with cwd = the city)
#
# Reads the fenced ```roster block from the spec's plan section:
#
#   # id | title | needs (comma-separated unit ids, optional)
#   storage  | Add the storage layer |
#   handlers | Add HTTP handlers     | storage
#
# and then:
#   1. creates one unit bead per line (metadata bf.unit_id, bf.spec_path);
#   2. adds a bd "blocks" edge for every `needs` entry;
#   3. creates one convoy tracking every unit bead;
#   4. slings roster-build onto that convoy.
# One line means one hand (or "one model implements the whole spec").
#
# Prints the convoy id and the workflow root id. Bash 3.2 compatible.
set -euo pipefail

spec=${1:?usage: roster-dispatch.sh <spec-file>}
[ -f "$spec" ] || { echo "roster-dispatch: no such spec: $spec" >&2; exit 2; }
city_dir=$(pwd -P)
spec_path=$(cd "$(dirname "$spec")" && pwd -P)/$(basename "$spec")

plan=$(awk '/^```roster[[:space:]]*$/ {inb=1; next} inb && /^```/ {exit} inb' "$spec" |
  sed -e 's/#.*$//' -e 's/[[:space:]]*$//' | awk 'NF')
[ -n "$plan" ] || { echo "roster-dispatch: $spec has no \`\`\`roster block" >&2; exit 2; }

trim() { printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'; }

# Validate before writing anything: ids unique and well formed, needs resolve.
ids=" "
while IFS='|' read -r id title needs; do
  id=$(trim "$id"); title=$(trim "$title")
  case "$id" in ''|*[!a-z0-9-]*) echo "roster-dispatch: bad unit id '$id'" >&2; exit 2;; esac
  [ -n "$title" ] || { echo "roster-dispatch: unit '$id' has no title" >&2; exit 2; }
  case "$ids" in *" $id "*) echo "roster-dispatch: duplicate unit id '$id'" >&2; exit 2;; esac
  ids="$ids$id "
done <<EOF
$plan
EOF
while IFS='|' read -r id title needs; do
  for n in $(trim "${needs:-}" | tr ',' ' '); do
    case "$ids" in *" $n "*) ;; *) echo "roster-dispatch: unit '$(trim "$id")' needs unknown unit '$n'" >&2; exit 2;; esac
  done
done <<EOF
$plan
EOF

# 1. Unit beads. A bash 3.2 "map" from unit id to bead id: lines of "id bead".
map=""
bead_of() { printf '%s\n' "$map" | awk -v k="$1" '$1 == k {print $2}'; }
while IFS='|' read -r id title needs; do
  id=$(trim "$id"); title=$(trim "$title")
  bead=$(gc bd create "$title" --silent \
    --description "Unit '$id' of the plan in $spec_path." \
    --metadata "{\"bf.unit_id\":\"$id\",\"bf.spec_path\":\"$spec_path\"}" 2>/dev/null)
  map="$map$id $bead
"
done <<EOF
$plan
EOF

# 2. Dependencies between units.
while IFS='|' read -r id title needs; do
  id=$(trim "$id")
  for n in $(trim "${needs:-}" | tr ',' ' '); do
    gc bd dep add "$(bead_of "$id")" "$(bead_of "$n")" >/dev/null 2>&1 ||
      { echo "roster-dispatch: cannot add $id -> $n (cycle?)" >&2; exit 3; }
  done
done <<EOF
$plan
EOF

# 3. The convoy is the run's unit list; a dashboard reads it with gc convoy status.
members=$(printf '%s\n' "$map" | awk 'NF {print $2}' | tr '\n' ' ')
# shellcheck disable=SC2086 # members is a space-separated id list
convoy=$(gc convoy create "roster: $(basename "$spec")" $members --owned --json 2>/dev/null |
  sed -n 's/.*"convoy_id":"\([^"]*\)".*/\1/p')
[ -n "$convoy" ] || { echo "roster-dispatch: convoy create failed" >&2; exit 3; }
gc bd update "$convoy" --set-metadata "bf.spec_path=$spec_path" >/dev/null 2>&1

# 4. One workflow over the convoy.
out=$(gc sling core.control-dispatcher "$convoy" --on roster-build \
  --scope-kind city --scope-ref "roster-$convoy" \
  --var "city_dir=$city_dir" --var "spec_path=$spec_path" 2>&1)
root=$(printf '%s\n' "$out" | sed -n 's/.*workflow \([^ ]*\) (formula.*/\1/p' | head -n 1)
[ -n "$root" ] || { echo "roster-dispatch: sling failed: $out" >&2; exit 3; }
echo "convoy=$convoy root=$root units=$(printf '%s\n' "$map" | awk 'NF' | wc -l | tr -d ' ')"
printf '%s' "$map" | awk 'NF {print "unit " $1 " = " $2}'
