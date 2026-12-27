#!/usr/bin/env bash
# city/create.sh — create a Bullet Farm city from the templates in city/.
#
# A city is its own directory (and, if you like, its own git repository),
# separate from the rig it works on. This script:
#
#   1. renders city.toml, pack.toml and providers.toml from city/ into the new
#      city, importing this pack by its absolute path, and writes the city's
#      machine-local identity (.gc/site.toml) and .claude/settings.json, which
#      keeps instruction files outside the rig out of its agents
#      (lib/agent-isolation.sh);
#   2. runs `gc init` (city store), `gc doctor --fix` for the built-in core
#      and bd imports, and `gc rig add` (declares the rig, binds its path in
#      .gc/site.toml, creates the rig store);
#   3. pins `dolt.auto-commit: on` in both stores and checks the pin;
#   4. stops the store servers it caused to start, leaving
#      nothing running.
#
# It refuses the pack's own repository and a rig whose tracked .beads/ is in use,
# keeps a tracked one out of a clean checkout, and ignores <rig>/.beads/ in the rig's .git/info/exclude, so nothing it or gc
# does changes or commits the rig's tracked files (docs/decisions/rig-store.md).
# The rig's .gitignore gains gc's runtime entries, left uncommitted.
#
# It does not register or start the city. Afterwards:
#   gc start <city>                   # registers it with the supervisor
#   gc --city <city> bulletfarm preflight
#
# The city names the pack by the path upgrades keep (bf_pack_installed in
# lib/common.sh). A city with stores under a temporary directory is refused,
# unless --allow-temporary or BULLETFARM_ALLOW_TEMPORARY=1 accepts it.
#
# When a step fails, the city keeps the marker $BF_SETUP_MARKER
# (lib/rig-setup.sh) and the same command starts it over.
#
# Exit codes: 0 created; 1 a step failed; 2 bad usage.

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: city/create.sh --city DIR --rig-name NAME --rig-path DIR [options]

  --city DIR          new city directory (must not already hold a city.toml)
  --rig-name NAME     rig name; first part of every routing identity
  --rig-path DIR      the repository to work on (a git work tree)
  --harness NAME      default harness: claude (default) or codex
  --default-branch B  rig mainline for gc (default: gc detects it)
  --preflight         run Bullet Farm readiness checks after store setup
  --city-name NAME    city name (default: basename of --city)
  --hq-prefix P       bead prefix of the city store (default: hq)
  --rig-prefix P      bead prefix of the rig store (default: from the rig name)
  --render-only       write the config files only: no gc init, no stores
  --allow-temporary   accept a city under a temporary directory, which the
                      system empties (for a trial)
  -h, --help          this help

When setup stops half-way, fix what it reports and run the same command
again: it starts the unfinished city over.
EOF
}

PACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/common.sh
. "$PACK_DIR/lib/common.sh"
# shellcheck source=lib/tiers.sh
. "$PACK_DIR/lib/tiers.sh"
# shellcheck source=lib/rig-setup.sh
. "$PACK_DIR/lib/rig-setup.sh"
# shellcheck source=lib/gate-env.sh
. "$PACK_DIR/lib/gate-env.sh"
# shellcheck source=lib/agent-isolation.sh
. "$PACK_DIR/lib/agent-isolation.sh"

CITY_DIR="" RIG_NAME="" RIG_PATH="" HARNESS="claude" CITY_NAME=""
HQ_PREFIX="hq" RIG_PREFIX="" RENDER_ONLY=0 DEFAULT_BRANCH="" PREFLIGHT=0

need_arg() { [ $# -ge 2 ] && [ -n "$2" ] || { bf_err "$1 needs a value"; usage >&2; exit 2; }; }
while [ $# -gt 0 ]; do
  case "$1" in
    --city)        need_arg "$@"; CITY_DIR="$2"; shift 2 ;;
    --rig-name)    need_arg "$@"; RIG_NAME="$2"; shift 2 ;;
    --rig-path)    need_arg "$@"; RIG_PATH="$2"; shift 2 ;;
    --harness)     need_arg "$@"; HARNESS="$2"; shift 2 ;;
    --default-branch) need_arg "$@"; DEFAULT_BRANCH="$2"; shift 2 ;;
    --preflight)   PREFLIGHT=1; shift ;;
    --city-name)   need_arg "$@"; CITY_NAME="$2"; shift 2 ;;
    --hq-prefix)   need_arg "$@"; HQ_PREFIX="$2"; shift 2 ;;
    --rig-prefix)  need_arg "$@"; RIG_PREFIX="$2"; shift 2 ;;
    --render-only) RENDER_ONLY=1; shift ;;
    --allow-temporary) export BULLETFARM_ALLOW_TEMPORARY=1; shift ;;
    -h|--help)     usage; exit 0 ;;
    *)             bf_err "unknown argument: $1"; usage >&2; exit 2 ;;
  esac
done

# --- validate ---------------------------------------------------------------
if [ -n "$DEFAULT_BRANCH" ]; then
  git check-ref-format --branch "$DEFAULT_BRANCH" >/dev/null && [[ "$DEFAULT_BRANCH" != @\{* ]] \
    || { bf_err "invalid default branch: $DEFAULT_BRANCH"; exit 2; }
fi
[ "$RENDER_ONLY:$PREFLIGHT" != 1:1 ] || { bf_err "--preflight requires stores"; exit 2; }
[ -n "$CITY_DIR" ] && [ -n "$RIG_NAME" ] && [ -n "$RIG_PATH" ] \
  || { bf_err "--city, --rig-name and --rig-path are required"; usage >&2; exit 2; }

# gc agent and rig names: a letter or digit, then letters, digits, - or _.
valid_name() { printf '%s' "$1" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9_-]*$'; }
valid_prefix() { printf '%s' "$1" | grep -Eq '^[a-z][a-z0-9]{0,7}$'; }

valid_name "$RIG_NAME" || { bf_err "bad --rig-name '$RIG_NAME' (letters, digits, - and _)"; exit 2; }
bf_harness_valid "$HARNESS" || { bf_err "bad --harness '$HARNESS' (known: $BF_HARNESSES)"; exit 2; }

if [ -z "$RIG_PREFIX" ]; then
  RIG_PREFIX="$(printf '%s' "$RIG_NAME" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9' | cut -c1-6)"
  case "$RIG_PREFIX" in [a-z]*) : ;; *) RIG_PREFIX="r$RIG_PREFIX" ;; esac
  [ "$RIG_PREFIX" = "$HQ_PREFIX" ] && RIG_PREFIX="${RIG_PREFIX}r"
fi
valid_prefix "$HQ_PREFIX" || { bf_err "bad --hq-prefix '$HQ_PREFIX' (a-z then a-z0-9, at most 8)"; exit 2; }
valid_prefix "$RIG_PREFIX" || { bf_err "bad --rig-prefix '$RIG_PREFIX' (a-z then a-z0-9, at most 8)"; exit 2; }
[ "$HQ_PREFIX" != "$RIG_PREFIX" ] || { bf_err "city and rig prefixes must differ ('$HQ_PREFIX')"; exit 2; }

[ -d "$RIG_PATH" ] || { bf_err "--rig-path does not exist: $RIG_PATH"; exit 2; }
RIG_PATH="$(cd "$RIG_PATH" && pwd)"
git -C "$RIG_PATH" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || { bf_err "--rig-path is not a git work tree: $RIG_PATH"; exit 2; }
if [ -z "$CITY_NAME" ]; then
  if [ -d "$CITY_DIR" ]; then CITY_NAME="$(basename "$(cd "$CITY_DIR" && pwd)")"; else CITY_NAME="$(basename "$CITY_DIR")"; fi
fi
valid_name "$CITY_NAME" || { bf_err "bad city name '$CITY_NAME'; pass --city-name"; exit 2; }
bf_rig_name_guard "$CITY_NAME" "$RIG_NAME" || { bf_err "pass another --rig-name or --city-name"; exit 2; }
# Also with --render-only: any later gc command on the city creates the rig
# store in <rig>/.beads.
bf_rig_guard "$RIG_PATH" || exit 2
[ "$RENDER_ONLY" -eq 1 ] || bf_refuse_temporary city "$CITY_DIR" || exit 2

if [ "$RENDER_ONLY" -eq 0 ] && [ -L "$RIG_PATH/.gitignore" ]; then
  bf_err "rig .gitignore is a symbolic link: $RIG_PATH/.gitignore"
  exit 1
fi
if [ -f "$CITY_DIR/city.toml" ] && ! bf_setup_unfinished "$CITY_DIR"; then
  bf_err "$CITY_DIR already holds a city.toml; refusing to overwrite it"
  exit 2
fi
# What the stores need is checked before anything is written, so a corrected
# host can run this again with the same --city.
if [ "$RENDER_ONLY" -eq 0 ]; then
  command -v gc >/dev/null 2>&1 || { bf_err "gc is not on PATH"; exit 1; }
  command -v bd >/dev/null 2>&1 || { bf_err "bd is not on PATH"; exit 1; }
  bf_dolt_identity || { bf_err "Dolt has no author identity, so gc cannot create the city's store; run: $BF_DOLT_IDENTITY_FIX"; exit 1; }
fi
mkdir -p "$CITY_DIR"
CITY_DIR="$(cd "$CITY_DIR" && pwd)"
case "$RIG_PATH/" in
  "$CITY_DIR"/*) bf_err "the rig must not live inside the city ($RIG_PATH)"; exit 2 ;;
esac
case "$CITY_DIR/" in
  "$RIG_PATH"/*) bf_err "the city must not live inside the rig ($CITY_DIR)"; exit 2 ;;
esac

# The tier table must be sound before it is copied anywhere.
bf_check_providers "$PACK_DIR/city/providers.toml" || exit 1

say() { printf '==> %s\n' "$*"; }

# --- 1. render --------------------------------------------------------------
# Escape a value for the replacement side of a sed s||| expression.
sed_escape() { printf '%s' "$1" | sed -e 's/[\\&|]/\\&/g'; }

render() {
  # render TEMPLATE OUTPUT
  sed -e "s|@BF_HARNESS@|$(sed_escape "$HARNESS")|g" \
      -e "s|@BF_RIG_NAME@|$(sed_escape "$RIG_NAME")|g" \
      -e "s|@BF_CITY_NAME@|$(sed_escape "$CITY_NAME")|g" \
      -e "s|@BF_PACK_SOURCE@|$(sed_escape "$PACK_SOURCE")|g" \
      "$1" > "$2"
  if grep -q '@BF_[A-Z_]*@' "$2"; then
    bf_err "unrendered placeholder left in $2"
    exit 1
  fi
}

PACK_SOURCE="$(bf_pack_installed "$PACK_DIR")"
# Until its first rig is bound the city is unfinished: its files are still
# the templates and its store is empty. gc init refuses a directory it has
# initialized before, so starting over removes what it made there; the
# settings init wrote (.gc/bulletfarm.conf) stay.
if bf_setup_unfinished "$CITY_DIR"; then
  say "starting over the unfinished setup of $CITY_DIR"
  [ "$RENDER_ONLY" -eq 1 ] || bf_store_servers_stop "$CITY_DIR" ||
    { bf_err "store servers of the unfinished city still run: pid $(bf_store_servers "$CITY_DIR" | tr '\n' ' ')"; exit 1; }
  find "$CITY_DIR/.gc" -mindepth 1 -maxdepth 1 ! -name bulletfarm ! -name 'bulletfarm.conf*' -exec rm -rf {} +
  rm -rf "$CITY_DIR/.beads"
fi
mkdir -p "$(dirname "$CITY_DIR/$BF_SETUP_MARKER")"
printf 'The setup of this city has not finished: run it again, or bulletfarm rig add.\n' > "$CITY_DIR/$BF_SETUP_MARKER"

say "rendering city config into $CITY_DIR"
render "$PACK_DIR/city/city.toml.in" "$CITY_DIR/city.toml"
render "$PACK_DIR/city/pack.toml.in" "$CITY_DIR/pack.toml"
cp -f "$PACK_DIR/city/providers.toml" "$CITY_DIR/providers.toml"
cp -f "$PACK_DIR/city/gitignore" "$CITY_DIR/.gitignore"

# The city's machine-local identity. gc 1.5.1 reads the name and prefix from
# here and warns when they are left in city.toml [workspace].
mkdir -p "$CITY_DIR/.gc"
cat > "$CITY_DIR/.gc/site.toml" <<EOF
workspace_name = "$CITY_NAME"
workspace_prefix = "$HQ_PREFIX"
EOF
# Before gc init, which makes the file it starts Claude Code agents with from
# this one. The wizard has saved the worktree base by now.
bf_agent_rules_write "$CITY_DIR" "$RIG_PATH" \
  "$(git config --file "$CITY_DIR/.gc/bulletfarm.conf" --get "rig.$RIG_NAME.worktreeBase" 2>/dev/null || printf '%s' "$CITY_DIR/worktrees/$RIG_NAME")" >/dev/null || exit 1

# Gates look for the project's tools where this shell finds them.
bf_gate_path_record "$CITY_DIR" || exit 1

if [ "$RENDER_ONLY" -eq 1 ]; then
  # Declare and bind the rig exactly as `gc rig add` would, without stores,
  # so `gc config show` sees the rig and its agents.
  cat >> "$CITY_DIR/city.toml" <<EOF

[[rigs]]
name = "$RIG_NAME"
prefix = "$RIG_PREFIX"
EOF
  if [ -n "$DEFAULT_BRANCH" ]; then
    # A git branch can contain a double quote (backslashes are already forbidden).
    printf 'default_branch = "%s"\n' "${DEFAULT_BRANCH//\"/\\\"}" >> "$CITY_DIR/city.toml"
  fi
  cat >> "$CITY_DIR/.gc/site.toml" <<EOF

[[rig]]
name = "$RIG_NAME"
path = "$RIG_PATH"
EOF
  # gc creates the rig store on first use; its bd init must not commit it.
  bf_rig_exclude_store "$RIG_PATH" || { bf_err "could not ignore $RIG_PATH/.beads/ in the rig's info/exclude"; exit 1; }
  rm -f "$CITY_DIR/$BF_SETUP_MARKER"
  say "rendered only (--render-only): no stores were created"
  exit 0
fi

# The store servers start on demand (gc 1.5.1 runs one bd proxy and Dolt
# server per store). Whatever happens next, do not leave them running.
stop_city() {
  # Nothing but the stores ran yet, so there is nothing else to stop.
  trap '' HUP INT TERM   # a second Ctrl-C must not leave a server behind
  bf_store_servers_stop "$CITY_DIR" "$RIG_PATH" ||
    bf_err "store servers of the new city still run: pid $(bf_store_servers "$CITY_DIR" "$RIG_PATH" | tr '\n' ' ')"
  [ ! -f "$CITY_DIR/$BF_SETUP_MARKER" ] ||
    bf_err "the setup of $CITY_DIR stopped half-way; fix what is reported above, then run the same command again"
}
trap stop_city EXIT

# --- 2. stores ---------------------------------------------------------------
say "gc init (city store, prefix $HQ_PREFIX)"
# --file + --preserve-existing: non-interactive, keeps the rendered files.
# --no-start: registering with the supervisor is the operator's decision.
gc init --file "$CITY_DIR/city.toml" --preserve-existing --no-start \
  --skip-provider-readiness --name "$CITY_NAME" "$CITY_DIR"

say "gc doctor --fix (built-in core and bd imports)"
# gc init --file does not write them; this check does, pinned to the copies
# bundled with this gc.
gc doctor --fix --check builtin-pack-imports --city "$CITY_DIR"

# The durability pin (lib/beads.sh), before the rig is added: whatever
# finishes the city after a failure there finds the store pinned.
say "pinning dolt.auto-commit: on in the city store"
bf_store_pin "$CITY_DIR" || { bf_err "could not pin $CITY_DIR/.beads/config.yaml"; exit 1; }

say "gc rig add $RIG_NAME (rig store, prefix $RIG_PREFIX)"
# The rig is declared by gc rig add, not by the template: on gc 1.5.1 a rig
# that is already declared makes gc rig add try to re-initialize a store whose
# server is not up yet, and it refuses.
bf_register_rig "$CITY_DIR" "$RIG_NAME" "$RIG_PATH" "$DEFAULT_BRANCH" "$RIG_PREFIX"

# --- 3. done -----------------------------------------------------------------
say "city created: $CITY_DIR"
if [ "$PREFLIGHT" -eq 1 ]; then
  # The stores are available until the exit trap stops the city.
  if ! env -u BULLETFARM_FORGE -u BULLETFARM_WORKTREE_BASE \
      "$PACK_DIR/bin/bulletfarm" --city "$CITY_DIR" --rig "$RIG_NAME" preflight --setup; then
    bf_err "city created, but preflight failed; fix the reported checks and rerun bulletfarm --city '$CITY_DIR' preflight"
    exit 1
  fi
  bf_setup_profile "$CITY_DIR" "$RIG_NAME" "$RIG_PATH"
  printf '\nNext: gc start "%s"\n' "$CITY_DIR"
  printf 'Once the control center runs, confirm the published model prices: bulletfarm --city "%s" prices published\n' "$CITY_DIR"
  exit 0
fi
cat <<EOF

Next:
  gc start "$CITY_DIR"
  gc --city "$CITY_DIR" bulletfarm preflight
EOF
