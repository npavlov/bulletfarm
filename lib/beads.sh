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
#   bf_checkout_hide_beads DIR   keep the .beads/ git tracks out of a checkout
#   bf_rig_beads_hidden DIR    true when a rig is set up that way
#   bf_rig_hide_problem DIR    why a rig cannot be, empty when it can
#   bf_rig_hide_beads DIR      set it up
#   bf_store_sync_remote DIR   print the remote DIR's store shares its issues with
#   bf_store_drop_sync_remote DIR   remove that setting
#   bf_store_servers DIR...        the pids of the servers of these stores
#   bf_store_servers_stop DIR...   stop them
#   bf_dolt_identity       true when Dolt has the author identity gc requires
#
# A rig's store lives in <rig>/.beads, where gc 1.5.1 rewrites config.yaml and
# metadata.json. That is only acceptable while git does not track them, or keeps
# the tracked ones out of the checkout (see docs/decisions/rig-store.md).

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

# The tracked paths under DIR/.beads/ that are meant to be on disk.
_bf_beads_on_disk() { git -C "$1" ls-files -v -- .beads 2>/dev/null | sed -n '/^[Ss] /!p'; }

# bf_checkout_hide_beads DIR — a project may track its own .beads/. A sparse
# checkout keeps those files in every commit and out of the directory, so nothing
# there reads the project's store and no commit changes it. Idempotent; a
# checkout that tracks no .beads/ stays an ordinary one.
bf_checkout_hide_beads() {
  [ -n "$(_bf_beads_on_disk "$1")" ] || return 0
  git -C "$1" sparse-checkout set --no-cone '/*' '!/.beads/' >&2 && [ -z "$(_bf_beads_on_disk "$1")" ] || {
    bf_err "could not keep the project's .beads/ out of the checkout $1"
    return 1
  }
}

# bf_rig_beads_hidden DIR — the rig's checkout leaves .beads/ to gc's store.
bf_rig_beads_hidden() {
  [ "$(git -C "$1" config --type=bool --get core.sparseCheckout 2>/dev/null)" = true ] &&
    [ "$(git -C "$1" config --type=bool --get sparse.expectFilesOutsideOfPatterns 2>/dev/null)" = true ] &&
    git -C "$1" sparse-checkout list 2>/dev/null | grep -Fxq '!/.beads/' &&
    [ -z "$(_bf_beads_on_disk "$1")" ]
}

# bf_rig_hide_problem DIR — why setup must not hide the .beads/ DIR tracks. Only
# files git can restore may leave the checkout: never a store somebody uses.
bf_rig_hide_problem() {
  local version
  version="$(git version | sed -E 's/^git version ([0-9]+)\.([0-9]+).*/\1 \2/')"
  # sparse.expectFilesOutsideOfPatterns came with git 2.36.
  if ! awk -v v="$version" 'BEGIN { split(v, n, " "); exit !(n[1] > 2 || (n[1] == 2 && n[2] >= 36)) }'; then
    echo "git 2.36 or later is needed to keep it apart from the rig's bead store"
  elif [ -n "$(git -C "$1" rev-parse --show-prefix 2>/dev/null)" ]; then
    echo "the rig is a subdirectory of its repository"
  elif [ "$(git -C "$1" config --type=bool --get core.sparseCheckout 2>/dev/null)" = true ]; then
    echo "this checkout has sparse checkout settings of its own"
  elif [ -n "$(git -C "$1" status --porcelain --untracked-files=all --ignored -- .beads 2>/dev/null)" ]; then
    echo "this checkout has a Beads store or changes of its own there"
  else
    case "$(git -C "$1" config --get core.hooksPath 2>/dev/null)" in
      .beads|.beads/*|*/.beads|*/.beads/*) echo "this checkout's git hooks run from there (core.hooksPath)" ;;
    esac
  fi
}

# bf_rig_hide_beads DIR — hide the tracked .beads/ and tell git to expect other
# files in its place. Before gc creates its store there: set later, git takes
# the store's files for changes of the project's.
bf_rig_hide_beads() {
  bf_checkout_hide_beads "$1" &&
    git -C "$1" config --worktree sparse.expectFilesOutsideOfPatterns true
}

# bf_store_sync_remote DIR — print sync.remote from DIR/.beads/config.yaml, in
# the nested form bd writes or as a dotted key. Prints nothing when unset.
bf_store_sync_remote() {
  local cfg="$1/.beads/config.yaml"
  [ -f "$cfg" ] || return 0
  awk '
    function value(s) { sub(/^[^:]*:[[:space:]]*/, "", s); sub(/[[:space:]]+#.*$/, "", s); gsub(/^["\047]|["\047][[:space:]]*$/, "", s); return s }
    /^[^[:space:]#]/ { block = ($0 ~ /^sync:[[:space:]]*(#.*)?$/) }
    /^sync\.remote:/ || (block && /^[[:space:]]+remote:/) { v = value($0); if (v != "") print v }
  ' "$cfg" | head -n 1
}

# bf_store_drop_sync_remote DIR — take sync.remote out of the store's config.
bf_store_drop_sync_remote() {
  local cfg="$1/.beads/config.yaml"
  [ -n "$(bf_store_sync_remote "$1")" ] || return 0
  awk '
    function flush() { if (held != "") print held; held = "" }
    /^sync\.remote:/ { next }
    /^[^[:space:]#]/ { held = ""; block = ($0 ~ /^sync:[[:space:]]*(#.*)?$/); if (block) { held = $0; next } }
    block && /^[[:space:]]+remote:/ { next }
    block && /^[[:space:]]+[^[:space:]#]/ { flush() }
    { print }
  ' "$cfg" > "$cfg.bf-tmp" && mv -f "$cfg.bf-tmp" "$cfg"
  [ -z "$(bf_store_sync_remote "$1")" ]
}

# bf_store_servers DIR... — the pids of the bd proxy and Dolt server of each
# directory's store. gc and bd detach them, so what ties one to its store is the
# data directory on its command line. The store itself need not exist any more.
bf_store_servers() {
  local dir real
  for dir in "$@"; do
    real="$(cd "$dir" 2>/dev/null && pwd -P)" || real="$dir"
    # /tmp and /var are links into /private on macOS; a server names either.
    # shellcheck disable=SC2009 # pgrep prints no command line on macOS
    ps axwwo pid=,command= | BF_STORE="${dir%/}/.beads/" BF_STORE_REAL="$real/.beads/" awk '
      function bare(path) { sub(/^\/private\//, "/", path); return path }
      BEGIN { a = bare(ENVIRON["BF_STORE"]); b = bare(ENVIRON["BF_STORE_REAL"]) }
      { n = split($2, exe, "/"); server = exe[n] " " $3 }
      server == "dolt sql-server" || server == "bd db-proxy-child" {
        line = $0; gsub(/ \/private\//, " /", line)
        if (index(line, " --config " a) || index(line, " --root " a) || index(line, " --config " b) || index(line, " --root " b)) print $1
      }'
  done | sort -u
}

# bf_store_servers_stop DIR... — stop the bd proxy and Dolt server of each
# directory's store; 1 when one still runs. For a city no agent ever ran in, not
# gc stop: on a city that is not running it starts the server first, to look up
# every session each agent could have, and cut short it leaves it running.
# bd stops them itself, but not those of a store it cannot open, such as one
# whose creation was interrupted: they get a signal, and after 5 seconds a kill.
bf_store_servers_stop() {
  local dir i pids signal=TERM
  for dir in "$@"; do
    [ -d "$dir/.beads" ] || continue
    BEADS_DIR="$dir/.beads" bd -C "$dir" dolt stop >/dev/null 2>&1 </dev/null || true
  done
  for ((i=0; i<100; i++)); do
    pids="$(bf_store_servers "$@")"
    [ -n "$pids" ] || return 0
    [ "$i" -lt 50 ] || signal=KILL
    # shellcheck disable=SC2086 # one pid per word
    kill "-$signal" $pids 2>/dev/null || true
    sleep 0.1
  done
  return 1
}

# bf_dolt_identity — gc creates a store only when Dolt's global configuration
# names an author; it does not take Git's. BF_DOLT_IDENTITY_FIX says how to
# set one. True also when dolt is missing: that is another check's finding.
BF_DOLT_IDENTITY_FIX='dolt config --global --add user.name "Your Name" && dolt config --global --add user.email "you@example.com"'
bf_dolt_identity() {
  command -v dolt >/dev/null 2>&1 || return 0
  [ -n "$(dolt config --global --get user.name 2>/dev/null)" ] && [ -n "$(dolt config --global --get user.email 2>/dev/null)" ]
}
