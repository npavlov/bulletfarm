# shellcheck shell=bash
# Both pack entry points resolve the explicit city and rig before reading gc.
bf_run_inspect() {
  local root city rig binary
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)" || return 2
  . "$root/lib/city-dir.sh"
  . "$root/lib/rig-dir.sh"
  city="$(bf_city_dir)" && rig="$(bf_rig_name "$city")" || return 2
  binary="${BULLETFARM_CC_BIN:-bulletfarm-cc}"
  if [ -z "${BULLETFARM_CC_BIN:-}" ] && ! command -v "$binary" >/dev/null; then
    binary="$root/control-center/bin/bulletfarm-cc"
  fi
  command -v "$binary" >/dev/null || { bf_err 'run inspection requires bulletfarm-cc'; return 2; }
  "$binary" inspect -city "$city" -rig "$rig" -db "${BULLETFARM_CC_DB:-}" "$@"
}
