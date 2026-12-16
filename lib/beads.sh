# shellcheck shell=bash
# lib/beads.sh — the durability pin on a bead store.
#
# Every bd write must be committed to Dolt as it happens. That is pinned ONCE
# per store, as `dolt.auto-commit: on` in <store>/.beads/config.yaml, by
# city/create.sh. Nothing passes a per-write flag. Preflight asserts the pin
# so a store that drifted fails before a run starts, not after a write is
# silently lost.
#
#   bf_store_pin    DIR    write the pin into DIR/.beads/config.yaml
#   bf_store_pinned DIR    true when the pin is present and "on"
#   bf_rig_tracked_beads DIR   list files under DIR/.beads/ that git tracks
#   bf_dolt_identity       true when Dolt has the author identity gc requires
#
# A rig's store lives in <rig>/.beads, where gc 1.5.1 rewrites config.yaml and
# metadata.json. That is only acceptable while git does not track them (see
# docs/decisions/rig-store.md).

[ -n "${BF_BEADS_SH:-}" ] && return 0
BF_BEADS_SH=1

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

BF_PIN_RE="^dolt\\.auto-commit:[[:space:]]*[\"']?on[\"']?[[:space:]]*(#.*)?$"

bf_store_pinned() {
  local cfg="$1/.beads/config.yaml"
  [ -f "$cfg" ] && grep -Eq "$BF_PIN_RE" "$cfg"
}

# bf_store_pin DIR — set `dolt.auto-commit: on`, replacing any other value.
# Written as a plain top-level key, the form bd itself writes for dotted keys.
# The file is edited directly because `bd config set` needs a reachable store.
bf_store_pin() {
  local cfg="$1/.beads/config.yaml"
  if [ ! -f "$cfg" ]; then
    bf_err "no bead store config at $cfg"
    return 1
  fi
  if grep -Eq '^dolt\.auto-commit:' "$cfg"; then
    sed -E 's/^dolt\.auto-commit:.*$/dolt.auto-commit: on/' "$cfg" > "$cfg.bf-tmp" \
      && mv -f "$cfg.bf-tmp" "$cfg"
  else
    # Make sure the appended key starts on its own line.
    if [ -s "$cfg" ] && [ -n "$(tail -c 1 "$cfg")" ]; then
      printf '\n' >> "$cfg"
    fi
    printf 'dolt.auto-commit: on\n' >> "$cfg"
  fi
  bf_store_pinned "$1"
}

# bf_rig_tracked_beads DIR — print the paths under DIR/.beads/ in the index of
# DIR's git repository, one per line. Prints nothing when none are tracked or
# DIR is not a git work tree.
bf_rig_tracked_beads() {
  git -C "$1" ls-files -- .beads 2>/dev/null || true
}

# bf_dolt_identity — gc creates a store only when Dolt's global configuration
# names an author; it does not take Git's. BF_DOLT_IDENTITY_FIX says how to
# set one. True also when dolt is missing: that is another check's finding.
BF_DOLT_IDENTITY_FIX='dolt config --global --add user.name "Your Name" && dolt config --global --add user.email "you@example.com"'
bf_dolt_identity() {
  command -v dolt >/dev/null 2>&1 || return 0
  [ -n "$(dolt config --global --get user.name 2>/dev/null)" ] && [ -n "$(dolt config --global --get user.email 2>/dev/null)" ]
}
