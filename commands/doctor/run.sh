#!/usr/bin/env bash
set -u
pack="${GC_PACK_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
. "$pack/lib/cli.sh"
. "$pack/lib/city-dir.sh"
. "$pack/lib/rig-dir.sh"
. "$pack/lib/rig-origin.sh"
. "$pack/lib/tiers.sh"
. "$pack/lib/beads.sh"
. "$pack/lib/city-pack.sh"
bf_cli_parse "$@" || exit 2
if [ "$BF_HELP" = 1 ]; then cat "$pack/commands/doctor/help.md"; exit 0; fi
if [ "${#BF_ARGS[@]}" -gt 0 ]; then bf_err 'doctor: unexpected arguments'; exit 2; fi

failed=0; checks=""
record() {
  local name="$1" ok="$2" detail="$3" fix="$4"
  if [ "$ok" = 1 ]; then fix=""; else failed=1; fi
  if [ "$BF_JSON" = 1 ]; then
    checks="${checks:+$checks,}{\"name\":$(bf_json_str "$name"),\"ok\":$(bf_json_bool "$ok"),\"detail\":$(bf_json_str "$detail"),\"fix\":$(bf_json_str "$fix")}"
  elif [ "$ok" = 1 ]; then
    printf 'ok    %-14s %s\n' "$name" "$detail"
  else
    printf 'FAIL  %-14s %s. %s\n' "$name" "$detail" "$fix"
  fi
}
version() {
  local name="$1" tool="$2" min="$3" actual out fix="Install $2 and make it available on PATH"
  shift 3
  if ! command -v "$tool" >/dev/null; then record "$name" 0 'executable missing' "$fix"; return; fi
  if ! out="$("$tool" "$@" 2>/dev/null)"; then record "$name" 0 'version check failed' "$fix"; return; fi
  actual="$(bf_first_version "$out")"
  if [ -z "$actual" ]; then record "$name" 0 'unrecognized version' "$fix"; return; fi
  if [ -n "$min" ] && ! bf_version_ge "$actual" "$min"; then
    record "$name" 0 "installed $actual" "Install $tool $min or newer"
  else
    record "$name" 1 "$actual" ""
  fi
}
harness=claude; forge="${BULLETFARM_FORGE:-github}"; host=""
if city="$(bf_city_dir 2>/dev/null)"; then
  harness="$(bf_city_harness "$city")"
  if ! bf_harness_valid "$harness"; then bf_err 'doctor: unknown city harness'; exit 2; fi
  bf_resolve_rig "$city" || exit 2
  bf_rig_origin "$BF_RIG_DIR"
  forge="${BF_RIG_FORGE:-${BF_ORIGIN_FORGE:-$forge}}"
  host="${BF_RIG_FORGE_HOST:-$BF_ORIGIN_HOST}"
elif [ -n "${BULLETFARM_CITY_DIR:-}${GC_CITY_PATH:-}${GC_CITY:-}${BULLETFARM_RIG:-}${BULLETFARM_RIG_DIR:-}" ]; then
  bf_err 'doctor: resolve the selected city and rig with --city and --rig'; exit 2
fi
case "$forge" in github) cli=gh ;; gitlab) cli=glab ;; *) bf_err 'doctor: expected github or gitlab'; exit 2 ;; esac
if [ -n "$city" ]; then
  problem="$(bf_city_pack_problem "$city" "$pack")"
  if [ -z "$problem" ]; then record city-pack 1 "Bullet Farm ${BF_PACK_VERSION:-of an unknown version} at $BF_PACK_SOURCE" ""; else
    record city-pack 0 "${problem%%
*}" "${problem#*
}"
  fi
fi
version gc "${GC_BIN:-gc}" "$(bf_pack_min_gc)" version
version bd bd "$BF_MIN_BD" version
version dolt dolt "" version
if bf_dolt_identity; then record dolt-identity 1 'author identity set' ""; else
  record dolt-identity 0 'Dolt has no author identity, so gc cannot create a store' "Run $BF_DOLT_IDENTITY_FIX"
fi
version tmux tmux "" -V
version git git "" --version
version jq jq "" --version
version ruby ruby 2.6 --version
version "$harness" "$harness" "" --version
version "$cli" "$cli" "" --version
if [ "$harness" = claude ]; then
  if claude auth status </dev/null >/dev/null 2>&1; then record harness-auth 1 authenticated ""; else
    record harness-auth 0 'Claude Code login unavailable' 'Run claude auth login'
  fi
fi
args=(auth status)
[ -z "$host" ] || args+=(--hostname "$host")
if "$cli" "${args[@]}" </dev/null >/dev/null 2>&1; then
  record forge-auth 1 "$forge authenticated" ""
else
  record forge-auth 0 "$forge login unavailable" "Run $cli auth login${host:+ --hostname $host}"
fi
if [ "$BF_JSON" = 1 ]; then printf '{"ready":%s,"checks":[%s]}\n' "$(bf_json_bool "$((1-failed))")" "$checks"; fi
exit "$failed"
