# shellcheck shell=bash
# lib/rig-dir.sh — resolve the rig: its name, its directory on this machine,
# and where run worktrees go.
#
#   . lib/rig-dir.sh
#   bf_resolve_rig "$CITY_DIR" || exit 2
#   echo "$BF_RIG_NAME $BF_RIG_DIR $BF_WORKTREE_BASE"
#
# Rig name, first hit wins:
#   1. $BULLETFARM_RIG
#   2. the [[rig]] bound at $BULLETFARM_RIG_DIR   (what `--rig <path>` sets)
#   3. $GC_RIG                      set by gc for rig-scoped agents
#   4. the only [[rig]] bound in <city>/.gc/site.toml (several = error)
#
# Rig directory, first hit wins:
#   1. $BULLETFARM_RIG_DIR
#   2. $GC_RIG_ROOT, when $GC_RIG names the same rig
#   3. the [[rig]] path bound for that name in <city>/.gc/site.toml
# Otherwise it prints why on stderr and returns 1. The rig is never derived
# from the city's location.
#
# Worktree base: $BULLETFARM_WORKTREE_BASE, then the init setting for this
# rig, then <city>/worktrees/<rig>. Run
# worktrees live outside the rig so the rig's own checkout is never touched.

[ -n "${BF_RIG_DIR_SH:-}" ] && return 0
BF_RIG_DIR_SH=1

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# bf_site_rigs CITY_DIR — print "name<TAB>path" for each [[rig]] in
# .gc/site.toml. A rig without a path prints an empty path.
bf_site_rigs() {
  local site="$1/.gc/site.toml"
  [ -f "$site" ] || return 0
  awk '
    function val(line) {
      sub(/^[^=]*=[[:space:]]*/, "", line)
      sub(/[[:space:]]*(#.*)?$/, "", line)
      if (line ~ /^".*"$/ || line ~ /^\047.*\047$/) line = substr(line, 2, length(line) - 2)
      return line
    }
    function flush() { if (inrig && name != "") printf "%s\t%s\n", name, path }
    /^[[:space:]]*\[\[rig\]\][[:space:]]*$/ { flush(); inrig = 1; name = ""; path = ""; next }
    /^[[:space:]]*\[/                      { flush(); inrig = 0; next }
    inrig && /^[[:space:]]*name[[:space:]]*=/ { name = val($0); next }
    inrig && /^[[:space:]]*path[[:space:]]*=/ { path = val($0); next }
    END { flush() }
  ' "$site"
}

# bf_rig_at_dir CITY_DIR DIR — print the name of the rig bound at DIR in
# .gc/site.toml (symlinks resolved); return 1 when none is.
bf_rig_at_dir() {
  local want n p
  want="$(cd "$2" 2>/dev/null && pwd -P)" || return 1
  while IFS="$(printf '\t')" read -r n p; do
    [ -n "$n" ] && [ -n "$p" ] && [ -d "$p" ] || continue
    if [ "$(cd "$p" && pwd -P)" = "$want" ]; then
      printf '%s\n' "$n"
      return 0
    fi
  done <<EOF
$(bf_site_rigs "$1")
EOF
  return 1
}

# bf_rig_name CITY_DIR — print the rig name.
bf_rig_name() {
  local city="$1" rigs count
  if [ -n "${BULLETFARM_RIG:-}" ]; then printf '%s\n' "$BULLETFARM_RIG"; return 0; fi
  if [ -n "${BULLETFARM_RIG_DIR:-}" ] && bf_rig_at_dir "$city" "$BULLETFARM_RIG_DIR"; then return 0; fi
  if [ -n "${BF_CLI_RIG_PATH:-}" ] && [ "$BF_CLI_RIG_PATH" = "${BULLETFARM_RIG_DIR:-}" ]; then
    bf_err "no rig is bound at $BF_CLI_RIG_PATH in $city"
    return 1
  fi
  if [ -n "${GC_RIG:-}" ]; then printf '%s\n' "$GC_RIG"; return 0; fi
  rigs="$(bf_site_rigs "$city")"
  count=0
  [ -n "$rigs" ] && count="$(printf '%s\n' "$rigs" | wc -l | tr -d ' ')"
  if [ "$count" -eq 1 ]; then
    printf '%s\n' "$rigs" | cut -f1
    return 0
  fi
  if [ "$count" -eq 0 ]; then
    bf_err "no rig is bound in $city/.gc/site.toml; set BULLETFARM_RIG and BULLETFARM_RIG_DIR, or bind one with 'gc rig add <dir> --name <rig>'"
  else
    bf_err "several rigs are bound in $city/.gc/site.toml ($(printf '%s\n' "$rigs" | cut -f1 | tr '\n' ' ')); set BULLETFARM_RIG to choose one"
  fi
  return 1
}

# bf_rig_dir CITY_DIR RIG_NAME — print the rig's absolute directory.
bf_rig_dir() {
  local city="$1" name="$2" src dir
  if [ -n "${BULLETFARM_RIG_DIR:-}" ]; then
    src=BULLETFARM_RIG_DIR; dir="$BULLETFARM_RIG_DIR"
  elif [ -n "${GC_RIG_ROOT:-}" ] && [ "${GC_RIG:-}" = "$name" ]; then
    src=GC_RIG_ROOT; dir="$GC_RIG_ROOT"
  else
    src="$city/.gc/site.toml"
    dir="$(bf_site_rigs "$city" | awk -F '\t' -v n="$name" '$1 == n { print $2; exit }')"
    if [ -z "$dir" ]; then
      bf_err "rig '$name' has no path in $src; set BULLETFARM_RIG_DIR, or bind it with 'gc rig add <dir> --name $name'"
      return 1
    fi
  fi
  if [ ! -d "$dir" ]; then
    bf_err "rig dir from $src does not exist: $dir"
    return 1
  fi
  (cd "$dir" && pwd)
}

# bf_resolve_rig CITY_DIR — set BF_RIG_NAME, BF_RIG_DIR, BF_WORKTREE_BASE.
bf_resolve_rig() {
  local city="$1"
  BF_RIG_NAME="$(bf_rig_name "$city")" || return 1
  BF_RIG_DIR="$(bf_rig_dir "$city" "$BF_RIG_NAME")" || return 1
  local settings="$city/.gc/bulletfarm.conf" base="" forge="" host=""
  if [ -f "$settings" ]; then
    base="$(git config --file "$settings" --get "rig.$BF_RIG_NAME.worktreeBase")" || [ "$?" -eq 1 ] || return 1
    host="$(git config --file "$settings" --get "rig.$BF_RIG_NAME.host")" || [ "$?" -eq 1 ] || return 1
    forge="$(git config --file "$settings" --get "rig.$BF_RIG_NAME.forge")" || [ "$?" -eq 1 ] || return 1
  fi
  BF_WORKTREE_BASE="${BULLETFARM_WORKTREE_BASE:-${base:-$city/worktrees/$BF_RIG_NAME}}"
  BF_RIG_FORGE="${BULLETFARM_FORGE:-$forge}"
  BF_RIG_FORGE_HOST="${BULLETFARM_FORGE_HOST:-$host}"
  export BF_RIG_NAME BF_RIG_DIR BF_WORKTREE_BASE
}
