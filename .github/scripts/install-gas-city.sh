#!/usr/bin/env bash
# .github/scripts/install-gas-city.sh — install gc and bd at the pack's floors
# for CI: gc at requires_gc in pack.toml, bd at BF_MIN_BD in lib/common.sh.
# Raising a floor there is enough to move CI with it.
#
#   .github/scripts/install-gas-city.sh [DEST]    default DEST: $RUNNER_TEMP/gascity-bin
#
# Downloads the release archives from github.com/gastownhall/{gascity,beads},
# checks each against the checksums file published with the same release,
# and puts gc and bd in DEST (added to $GITHUB_PATH when it is set).
# Linux and macOS, amd64 and arm64. Exit 0 installed, 1 failed.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DEST="${1:-${RUNNER_TEMP:-/tmp}/gascity-bin}"

gc_version="$(sed -n 's/^requires_gc *= *">= *\([0-9][0-9.]*\)".*/\1/p' "$ROOT/pack.toml")"
bd_version="$(sed -n 's/^BF_MIN_BD="\([0-9][0-9.]*\)".*/\1/p' "$ROOT/lib/common.sh")"
[ -n "$gc_version" ] || { echo "install-gas-city: no requires_gc = \">=X.Y.Z\" in pack.toml" >&2; exit 1; }
[ -n "$bd_version" ] || { echo "install-gas-city: no BF_MIN_BD=\"X.Y.Z\" in lib/common.sh" >&2; exit 1; }

case "$(uname -s)" in
  Linux) os=linux ;;
  Darwin) os=darwin ;;
  *) echo "install-gas-city: unsupported OS $(uname -s)" >&2; exit 1 ;;
esac
case "$(uname -m)" in
  x86_64|amd64) arch=amd64 ;;
  arm64|aarch64) arch=arm64 ;;
  *) echo "install-gas-city: unsupported CPU $(uname -m)" >&2; exit 1 ;;
esac

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$DEST"

# fetch REPO VERSION ARCHIVE CHECKSUMS BINARY
fetch() {
  local repo="$1" version="$2" archive="$3" sums="$4" binary="$5"
  local base="https://github.com/gastownhall/$repo/releases/download/v$version"
  echo "==> $repo $version: $archive"
  curl -fsSL --retry 3 -o "$work/$archive" "$base/$archive"
  curl -fsSL --retry 3 -o "$work/$sums" "$base/$sums"
  local want got
  want="$(awk -v f="$archive" '$2 == f || $2 == "*" f { print $1 }' "$work/$sums")"
  got="$(sha256 "$work/$archive")"
  if [ -z "$want" ] || [ "$want" != "$got" ]; then
    echo "install-gas-city: checksum mismatch for $archive (want ${want:-none}, got $got)" >&2
    return 1
  fi
  mkdir -p "$work/$repo"
  tar -xzf "$work/$archive" -C "$work/$repo"
  install -m 0755 "$work/$repo/$binary" "$DEST/$binary"
}

fetch gascity "$gc_version" "gascity_${gc_version}_${os}_${arch}.tar.gz" "gascity_${gc_version}_checksums.txt" gc
fetch beads "$bd_version" "beads_${bd_version}_${os}_${arch}.tar.gz" checksums.txt bd

if [ -n "${GITHUB_PATH:-}" ]; then echo "$DEST" >> "$GITHUB_PATH"; fi
echo "==> installed into $DEST"
"$DEST/gc" version
"$DEST/bd" version
