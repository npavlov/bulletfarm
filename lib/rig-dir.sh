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
#
# Forge: BULLETFARM_FORGE, BULLETFARM_FORGE_REPO and BULLETFARM_FORGE_HOST,
# then the rig's settings in <city>/.gc/bulletfarm.conf (rig.<name>.forge,
# .repository, .host; .repo is read when .repository is absent) set
# BF_RIG_FORGE, BF_RIG_FORGE_REPO and BF_RIG_FORGE_HOST. bf_rig_forge adds
# what the origin remote shows for anything still unset, and
# bf_rig_forge_check says which setting to fix when the result is unusable.

[ -n "${BF_RIG_DIR_SH:-}" ] && return 0
BF_RIG_DIR_SH=1

# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# shellcheck source=lib/rig-origin.sh
. "$(dirname "${BASH_SOURCE[0]}")/rig-origin.sh"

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

# bf_resolve_rig CITY_DIR — set BF_RIG_NAME, BF_RIG_DIR, BF_WORKTREE_BASE, and
# export BULLETFARM_FORGE_CONFIG_DIR (rig.<name>.forgeConfigDir) and
# BULLETFARM_FORGE_ENV (the city's forge env file) unless already set.
bf_resolve_rig() {
  local city="$1"
  BF_RIG_NAME="$(bf_rig_name "$city")" || return 1
  BF_RIG_DIR="$(bf_rig_dir "$city" "$BF_RIG_NAME")" || return 1
  local settings="$city/.gc/bulletfarm.conf" base="" forge="" host="" repo="" cli_config=""
  if [ -f "$settings" ]; then
    base="$(git config --file "$settings" --get "rig.$BF_RIG_NAME.worktreeBase")" || [ "$?" -eq 1 ] || return 1
    cli_config="$(git config --file "$settings" --get "rig.$BF_RIG_NAME.forgeConfigDir")" || [ "$?" -eq 1 ] || return 1
    host="$(git config --file "$settings" --get "rig.$BF_RIG_NAME.host")" || [ "$?" -eq 1 ] || return 1
    forge="$(git config --file "$settings" --get "rig.$BF_RIG_NAME.forge")" || [ "$?" -eq 1 ] || return 1
    repo="$(git config --file "$settings" --get "rig.$BF_RIG_NAME.repository")" || [ "$?" -eq 1 ] || return 1
    if [ -z "$repo" ]; then
      repo="$(git config --file "$settings" --get "rig.$BF_RIG_NAME.repo")" || [ "$?" -eq 1 ] || return 1
    fi
  fi
  BF_RIG_SETTINGS="$settings"
  BF_WORKTREE_BASE="${BULLETFARM_WORKTREE_BASE:-${base:-$city/worktrees/$BF_RIG_NAME}}"
  BF_RIG_FORGE="${BULLETFARM_FORGE:-$forge}"
  BF_RIG_FORGE_REPO="${BULLETFARM_FORGE_REPO:-$repo}"
  BF_RIG_FORGE_HOST="${BULLETFARM_FORGE_HOST:-$host}"
  # Where the forge CLI's login is and the city's forge tokens, for forge
  # calls run with HOME set to the city (lib/forge-env.sh).
  BULLETFARM_FORGE_CONFIG_DIR="${BULLETFARM_FORGE_CONFIG_DIR:-$cli_config}"
  BULLETFARM_FORGE_ENV="${BULLETFARM_FORGE_ENV:-$city/.gc/bulletfarm/forge.env}"
  export BF_RIG_NAME BF_RIG_DIR BF_WORKTREE_BASE BULLETFARM_FORGE_CONFIG_DIR BULLETFARM_FORGE_ENV
}

# bf_rig_forge — after bf_resolve_rig, the rig's forge in BF_FORGE_KIND,
# BF_FORGE_REPOSITORY and BF_FORGE_HOSTNAME: the environment and the rig's
# settings first, then what the origin remote shows.
bf_rig_forge() {
  bf_rig_origin "$BF_RIG_DIR"
  BF_FORGE_KIND="${BF_RIG_FORGE:-$BF_ORIGIN_FORGE}"
  BF_FORGE_REPOSITORY="${BF_RIG_FORGE_REPO:-$BF_ORIGIN_REPO}"
  BF_FORGE_HOSTNAME="${BF_RIG_FORGE_HOST:-$BF_ORIGIN_HOST}"
}

# bf_rig_forge_check [FORGE REPO HOST] — return 0 when the rig's forge (from
# bf_rig_forge, or the arguments) can be used. Otherwise print one line on
# stdout that names the setting to fix, and return 1.
bf_rig_forge_check() {
  local forge="${1-$BF_FORGE_KIND}" repo="${2-$BF_FORGE_REPOSITORY}" host="${3-$BF_FORGE_HOSTNAME}"
  local key="rig.$BF_RIG_NAME" file="${BF_RIG_SETTINGS:-.gc/bulletfarm.conf}"
  case "$forge" in
    github|gitlab) ;;
    '') printf "rig '%s' has no forge: set %s.forge to github or gitlab in %s (or BULLETFARM_FORGE)\n" "$BF_RIG_NAME" "$key" "$file"
        return 1 ;;
    *) printf "%s.forge must be github or gitlab, not '%s' (%s, or BULLETFARM_FORGE)\n" "$key" "$forge" "$file"
       return 1 ;;
  esac
  if [ -z "$repo" ]; then
    printf "rig '%s' has no forge repository and its origin remote names none: set %s.repository to owner/name (GitHub) or group[/subgroup]/project (GitLab) in %s (or BULLETFARM_FORGE_REPO)\n" \
      "$BF_RIG_NAME" "$key" "$file"
    return 1
  fi
  if [[ ! "$repo" =~ ^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)+$ ]] || [[ "/$repo/" == */../* ]] || [[ "/$repo/" == */./* ]] ||
      { [ "$forge" = github ] && [[ "$repo" == */*/* ]]; }; then
    printf "%s.repository must be owner/name (GitHub) or group[/subgroup]/project (GitLab), not '%s' (%s, or BULLETFARM_FORGE_REPO)\n" \
      "$key" "$repo" "$file"
    return 1
  fi
  if [ -n "$host" ] && [[ ! "$host" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?$ ]]; then
    printf "%s.host must be a host name, not '%s' (%s, or BULLETFARM_FORGE_HOST)\n" "$key" "$host" "$file"
    return 1
  fi
}
