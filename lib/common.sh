# shellcheck shell=bash
# lib/common.sh — small helpers shared by every Bullet Farm script.
#
# Source it; it defines functions only. Bash 3.2 compatible.

# Guard against double sourcing.
[ -n "${BF_COMMON_SH:-}" ] && return 0
BF_COMMON_SH=1

# Lowest bd this pack is tested against (gc's floor lives in pack.toml).
BF_MIN_BD="1.3.4"

bf_err() { printf 'bulletfarm: %s\n' "$*" >&2; }

# bf_pack_dir — the pack root (the directory above lib/). gc sets GC_PACK_DIR
# for pack commands; outside gc the library's own location decides.
bf_pack_dir() {
  if [ -n "${GC_PACK_DIR:-}" ] && [ -f "${GC_PACK_DIR}/pack.toml" ]; then
    printf '%s\n' "$GC_PACK_DIR"
  else
    (cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
  fi
}

# bf_version_ge HAVE WANT — true when version HAVE >= WANT. Compares up to
# three numeric dot-separated parts; anything after a "-" or "+" is ignored.
bf_version_ge() {
  local have="${1%%[-+]*}" want="${2%%[-+]*}"
  local h1 h2 h3 w1 w2 w3
  IFS=. read -r h1 h2 h3 <<EOF
$have
EOF
  IFS=. read -r w1 w2 w3 <<EOF
$want
EOF
  h1=${h1:-0}; h2=${h2:-0}; h3=${h3:-0}
  w1=${w1:-0}; w2=${w2:-0}; w3=${w3:-0}
  case "$h1$h2$h3$w1$w2$w3" in *[!0-9]*) return 2 ;; esac
  [ "$h1" -gt "$w1" ] && return 0
  [ "$h1" -lt "$w1" ] && return 1
  [ "$h2" -gt "$w2" ] && return 0
  [ "$h2" -lt "$w2" ] && return 1
  [ "$h3" -ge "$w3" ]
}

# bf_first_version TEXT — the first x.y.z found in TEXT.
bf_first_version() {
  printf '%s\n' "$1" | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n 1
}

# bf_pack_min_gc — the minimum gc version from pack.toml's requires_gc.
bf_pack_min_gc() {
  local pack_toml
  pack_toml="$(bf_pack_dir)/pack.toml"
  [ -f "$pack_toml" ] || return 1
  bf_first_version "$(grep -E '^[[:space:]]*requires_gc[[:space:]]*=' "$pack_toml" | head -n 1)"
}

# bf_pack_version — the product version: `version` in pack.toml's [pack]
# table. It is the one place the version is written; the control center build
# (control-center/Makefile) and tools/release.sh read it from there too.
bf_pack_version() {
  local pack_toml version
  pack_toml="$(bf_pack_dir)/pack.toml"
  [ -f "$pack_toml" ] || return 1
  version="$(sed -n 's/^version = "\([^"]*\)".*/\1/p' "$pack_toml" | head -n 1)"
  [ -n "$version" ] || return 1
  printf '%s\n' "$version"
}
