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

# bf_pack_version [DIR] — the product version: `version` in pack.toml's [pack]
# table, of this pack or of the one in DIR. It is the one place the version is
# written; the control center build (control-center/Makefile) and
# tools/release.sh read it from there too.
bf_pack_version() {
  local pack_toml version
  pack_toml="${1:-$(bf_pack_dir)}/pack.toml"
  [ -f "$pack_toml" ] || return 1
  version="$(sed -n 's/^version = "\([^"]*\)".*/\1/p' "$pack_toml" | head -n 1)"
  [ -n "$version" ] || return 1
  printf '%s\n' "$version"
}

BF_PACK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"

# bf_pack_installed PACK — the path a city, a gate or an operator should name
# for the installation PACK belongs to: the one every upgrade keeps.
#   Homebrew          PREFIX/opt/bulletfarm/libexec/bulletfarm/current, not
#                     PREFIX/Cellar/bulletfarm/VERSION/..., which it deletes
#   tools/install.sh  PREFIX/libexec/bulletfarm/current, not .../build.XXXXXX
# A checkout, or an installation without that link, has only PACK itself.
bf_pack_installed() {
  local stable=""
  case "$1" in
    */Cellar/bulletfarm/*/libexec/bulletfarm/*) stable="${1%%/Cellar/bulletfarm/*}/opt/bulletfarm/libexec/bulletfarm/current" ;;
    */libexec/bulletfarm/*) stable="${1%/*}/current" ;;
  esac
  if [ -n "$stable" ] && [ -f "$stable/pack.toml" ]; then printf '%s\n' "$stable"; else printf '%s\n' "$1"; fi
}

# bf_installed_path FILE — FILE, a path in this pack, under bf_pack_installed.
# What is written into a city and run later (a gate script) names this path:
# the versioned one stops existing when the version is removed.
bf_installed_path() {
  case "$1" in
    "$BF_PACK_ROOT"/*) printf '%s%s\n' "$(bf_pack_installed "$BF_PACK_ROOT")" "${1#"$BF_PACK_ROOT"}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# bf_refuse_temporary WHAT DIR — fail, saying why, when DIR is a temporary
# directory (bf_temporary_dir) and BULLETFARM_ALLOW_TEMPORARY is not 1, which
# --allow-temporary sets.
bf_refuse_temporary() {
  [ "${BULLETFARM_ALLOW_TEMPORARY:-0}" != 1 ] && bf_temporary_dir "$2" || return 0
  bf_err "the $1 is under a temporary directory: $2"
  bf_err "the system empties it (macOS after about three days without access), and the $1 is lost while its services keep running; choose a permanent directory, or pass --allow-temporary for a trial"
  return 1
}

# bf_temporary_dir DIR — true when DIR (existing or not, symlinks resolved as
# far as it exists) is under a directory the system empties: macOS removes
# files in /tmp after about three days without access. The same list as
# TempRoots in control-center/internal/service.
bf_temporary_dir() {
  local path="$1" rest="" root
  while [ ! -d "$path" ] && [ "$path" != / ] && [ "$path" != . ]; do
    rest="/$(basename "$path")$rest"; path="$(dirname "$path")"
  done
  path="$(cd -P "$path" 2>/dev/null && pwd -P)$rest"
  for root in /tmp /private/tmp /var/tmp /private/var/tmp /var/folders /private/var/folders /dev/shm /run/user "${TMPDIR:-}"; do
    root="${root%/}"
    [ -n "$root" ] || continue
    case "$path/" in "$root"/*) return 0 ;; esac
    [ ! -d "$root" ] || case "$path/" in "$(cd -P "$root" && pwd -P)"/*) return 0 ;; esac
  done
  return 1
}
