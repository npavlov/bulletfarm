#!/usr/bin/env bash
# Point a city at the installed pack. See help.md.
set -uo pipefail
PACK_DIR="${GC_PACK_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
. "$PACK_DIR/lib/cli.sh"
. "$PACK_DIR/lib/city-dir.sh"
. "$PACK_DIR/lib/city-pack.sh"
. "$PACK_DIR/lib/gate-env.sh"
bf_cli_parse "$@" || exit 2
if [ "$BF_HELP" -eq 1 ]; then cat "$PACK_DIR/commands/upgrade-city/help.md"; exit 0; fi
check=0 force=0
for arg in ${BF_ARGS[@]+"${BF_ARGS[@]}"}; do
  case "$arg" in
    --check) check=1 ;;
    --force) force=1 ;;
    *) bf_err "upgrade-city: unknown argument: $arg"; exit 2 ;;
  esac
done
city="$(bf_city_dir)" || exit 2
installed="$(bf_pack_installed "$PACK_DIR")"
bf_city_pack "$city"
state="$BF_PACK_STATE"
# A city whose pack is gone cannot be read until it names one that exists.
runs="" runs_known=1
if [ "$state" != missing ]; then runs="$(bf_city_active_runs "$city")" || runs_known=0; fi

document() {
  jq -n --arg city "$city" --arg state "$state" --arg source "$BF_PACK_SOURCE" --arg version "$BF_PACK_VERSION" \
    --arg installed "$installed" --arg installed_version "$(bf_pack_version "$installed")" --arg runs "$runs" \
    '{city: $city, packState: $state, source: $source, version: $version, installed: $installed,
      installedVersion: $installed_version, activeRuns: ($runs | split("\n") | map(select(. != "")))}'
}

if [ "$check" -eq 1 ]; then
  if [ "$BF_JSON" -eq 1 ]; then
    document
  else
    printf 'City pack:  %s (%s)\n' "${BF_PACK_SOURCE:-none}" "${BF_PACK_VERSION:-no version}"
    printf 'Installed:  %s (%s)\n' "$installed" "$(bf_pack_version "$installed")"
    if [ "$runs_known" -eq 0 ]; then printf 'In flight:  unknown, gc could not list the runs\n'
    elif [ -n "$runs" ]; then printf 'In flight:  %s\n' "$(printf '%s' "$runs" | tr '\n' ' ')"; fi
    [ "$state" = current ] || bf_city_pack_problem "$city" "$PACK_DIR"
  fi
  [ "$state" = current ]; exit
fi

if [ "$force" -eq 0 ]; then
  if [ "$runs_known" -eq 0 ]; then
    bf_err "upgrade-city: cannot tell whether a run is in flight, because gc could not list the city's beads; start the city (gc start '$city'), or pass --force"
    exit 1
  fi
  if [ -n "$runs" ]; then
    bf_err "upgrade-city: runs in flight: $(printf '%s' "$runs" | tr '\n' ' ' | sed 's/ $//; s/ /, /g'). Changing the pack restarts their agents, which loses the attempt they are on, and can fail a gate that is checking work. Let them finish or abort them, or pass --force"
    exit 1
  fi
fi

lock="$city/.bulletfarm-init.lock"
mkdir "$lock" 2>/dev/null || { bf_err "upgrade-city: another setup holds $lock"; exit 1; }
trap 'rmdir "$lock"' EXIT
before="$(cat "$(bf_gate_path_file "$city")" 2>/dev/null)"
bf_gate_path_record "$city" || exit 2
changes="$(ruby --disable-gems "$PACK_DIR/commands/upgrade-city/repoint.rb" "$city" "$BF_PACK_SOURCE" "$installed" "$(bf_gate_path_line "$city")")" ||
  { bf_err "upgrade-city: could not move $city"; exit 2; }
[ "$before" = "$(cat "$(bf_gate_path_file "$city")")" ] || changes="${changes:+$changes
}gates look for programs in this shell's PATH first"
next=""
add_next() { next="${next:+$next
}$1"; }
if "${GC_BIN:-gc}" reload "$city" >/dev/null 2>&1; then
  changes="${changes:+$changes
}the running city loaded the pack"
else
  add_next "start the city: gc start '$city'"
fi
add_next "if its control center was upgraded too, restart it: bulletfarm-cc service restart"
if [ "$state" = missing ]; then
  runs="$(bf_city_active_runs "$city")" || runs=""
  [ -z "$runs" ] || add_next "look at the runs that were in flight when the old version was removed ($(printf '%s' "$runs" | tr '\n' ' ' | sed 's/ $//; s/ /, /g')): they go on with the installed version, and resume continues one whose step failed"
fi
bf_city_pack "$city"; state="$BF_PACK_STATE"

rigs="${BULLETFARM_RIG:-${BULLETFARM_RIG_DIR:-$(bf_site_rigs "$city" | cut -f1)}}"
ready=1 failed='[]'
while IFS= read -r rig; do
  args=(--city "$city" --json)
  [ -z "$rig" ] || args+=(--rig "$rig")
  report="$("$BASH" "$PACK_DIR/commands/preflight/run.sh" "${args[@]}")" || ready=0
  failed="$(jq -c --argjson all "$failed" '$all + [.checks[] | select(.ok | not)]' <<< "$report")" ||
    { bf_err "upgrade-city: the city moved, but preflight could not run; run bulletfarm --city '$city' preflight"; exit 2; }
done <<< "$rigs"

if [ "$BF_JSON" -eq 1 ]; then
  document | jq --arg changes "$changes" --arg next "$next" --argjson ready "$(bf_json_bool "$ready")" --argjson checks "$failed" \
    'def lines: split("\n") | map(select(. != "")); . + {changes: ($changes | lines), next: ($next | lines), ready: $ready, checks: $checks}'
else
  printf '%s\n' "${changes:-nothing to change: $city already uses $installed}"
  jq -r '.[] | "FAIL  \(.name): \(.detail)" + (if .fix == "" then "" else "; \(.fix)" end)' <<< "$failed"
  printf 'preflight: %s\n\nNext:\n' "$([ "$ready" -eq 1 ] && echo ready || echo 'not ready')"
  printf '%s\n' "$next" | sed 's/^/  /'
fi
[ "$ready" -eq 1 ]
