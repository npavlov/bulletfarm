# shellcheck shell=bash
# lib/city-dir.sh — resolve the city directory.
#
#   . lib/city-dir.sh
#   CITY_DIR="$(bf_city_dir)" || exit 2
#
# First hit wins:
#   1. $BULLETFARM_CITY_DIR            operator override
#   2. $GC_CITY_PATH, then $GC_CITY    set by gc for pack commands and agents
#   3. the nearest directory at or above $PWD holding city.toml and .gc/
# Otherwise it prints why on stderr and returns 1. It never guesses from the
# rig: a city and its rig are independent directories.
#
# A candidate must contain city.toml; an override pointing elsewhere is an
# error, not a reason to fall through to the next source.

[ -n "${BF_CITY_DIR_SH:-}" ] && return 0
BF_CITY_DIR_SH=1

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

_bf_city_check() {
  # _bf_city_check SOURCE DIR — print the absolute DIR if it is a city.
  local src="$1" dir="$2"
  if [ ! -d "$dir" ]; then
    bf_err "city dir from $src does not exist: $dir"
    return 1
  fi
  if [ ! -f "$dir/city.toml" ]; then
    bf_err "city dir from $src has no city.toml: $dir"
    return 1
  fi
  (cd "$dir" && pwd)
}

bf_city_dir() {
  if [ -n "${BULLETFARM_CITY_DIR:-}" ]; then
    _bf_city_check BULLETFARM_CITY_DIR "$BULLETFARM_CITY_DIR"
    return
  fi
  if [ -n "${GC_CITY_PATH:-}" ]; then
    _bf_city_check GC_CITY_PATH "$GC_CITY_PATH"
    return
  fi
  if [ -n "${GC_CITY:-}" ]; then
    _bf_city_check GC_CITY "$GC_CITY"
    return
  fi
  local dir
  dir="$(pwd)"
  while :; do
    if [ -f "$dir/city.toml" ] && [ -d "$dir/.gc" ]; then
      printf '%s\n' "$dir"
      return 0
    fi
    [ "$dir" = "/" ] && break
    dir="$(dirname "$dir")"
  done
  bf_err "cannot find the city: set BULLETFARM_CITY_DIR, or run from inside a city (a directory with city.toml and .gc/)"
  return 1
}
