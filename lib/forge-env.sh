# shellcheck shell=bash
# lib/forge-env.sh — the forge CLI's credentials, as gates must find them.
#
# Gas City runs a gate's exec check in a reduced environment: HOME is the
# city directory and only PATH, TMPDIR and the GC_* and BEADS_* variables
# pass. So gh and glab look for their configuration under the city and find
# no login, git reads no global configuration (no global credential helper),
# and a login kept only in the macOS keychain, which is found through HOME,
# is out of reach. The same commands work in the operator's shell.
#
# Every forge call (lib/forge.sh) and the publication gate's push therefore
# apply, before running gh, glab or git:
#
#   - the forge CLI's configuration directory: GH_CONFIG_DIR or
#     GLAB_CONFIG_DIR from the rig's setting rig.<name>.forgeConfigDir
#     (recorded at setup), else the variable already set, else the CLI's
#     default under XDG_CONFIG_HOME or under the user's home from the
#     password database;
#   - the tokens in the city's forge env file, <city>/.gc/bulletfarm/forge.env:
#     KEY=VALUE lines, blank lines and # comments ignored, keys from
#     BF_FORGE_ENV_KEYS only. It must be a regular file owned by the user with
#     no group or other permission bits (chmod 600); it lives in the city,
#     outside every repository.
#
# A CLI login readable from a file (`gh auth login --insecure-storage`, or
# glab's default) or a token in the file works for gates; a login kept only in
# the keychain does not. See docs/forge.md, "Push credentials".
#
#   bf_forge_env_path CITY             the forge env file's path
#   bf_forge_env_load FILE             export its tokens; an absent file sets
#                                      nothing. Returns 2 with
#                                      BF_FORGE_ENV_ERROR when the file is
#                                      unsafe or malformed (no value in it)
#   bf_forge_cli_config_dir FORGE [CONFIGURED]
#                                      the CLI's configuration directory
#   bf_forge_env_apply FORGE CONFIGURED FILE
#                                      export the directory and the tokens

[ -n "${BF_FORGE_ENV_SH:-}" ] && return 0
BF_FORGE_ENV_SH=1

BF_FORGE_ENV_KEYS='GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN GITLAB_TOKEN GL_TOKEN'

bf_forge_env_path() { printf '%s/.gc/bulletfarm/forge.env\n' "$1"; }

bf_forge_env_load() {
  local file="$1" line key value perms n=0
  BF_FORGE_ENV_ERROR=""
  [ -n "$file" ] || return 0
  [ -e "$file" ] || [ -L "$file" ] || return 0
  if [ -L "$file" ] || [ ! -f "$file" ]; then
    BF_FORGE_ENV_ERROR="the forge env file $file must be a regular file"; return 2
  fi
  if [ ! -O "$file" ]; then
    BF_FORGE_ENV_ERROR="the forge env file $file must be owned by the user gc runs as"; return 2
  fi
  perms="$(ls -ln "$file" | cut -c5-10)"
  if [ "$perms" != ------ ]; then
    BF_FORGE_ENV_ERROR="the forge env file $file is readable by other users; run: chmod 600 '$file'"; return 2
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line="${line%$'\r'}"
    case "$line" in ''|'#'*) continue ;; esac
    key="${line%%=*}"
    value="${line#*=}"
    if [ "$key" = "$line" ]; then
      BF_FORGE_ENV_ERROR="the forge env file $file line $n is not KEY=VALUE"; return 2
    fi
    case " $BF_FORGE_ENV_KEYS " in
      *" $key "*) ;;
      *) BF_FORGE_ENV_ERROR="the forge env file $file line $n names $key; expected one of: $BF_FORGE_ENV_KEYS"; return 2 ;;
    esac
    case "$value" in \"*\") value="${value#\"}"; value="${value%\"}" ;; \'*\') value="${value#\'}"; value="${value%\'}" ;; esac
    if [ -z "$value" ]; then
      BF_FORGE_ENV_ERROR="the forge env file $file line $n gives $key no value"; return 2
    fi
    export "$key=$value"
  done < "$file"
}

# The user's home from the password database: a gate's HOME is the city.
_bf_forge_user_home() {
  local user
  user="$(id -un 2>/dev/null)" && [[ "$user" =~ ^[A-Za-z0-9._][A-Za-z0-9._-]*$ ]] || return 1
  eval "printf '%s\n' ~$user"
}

bf_forge_cli_config_dir() {
  local forge="$1" configured="${2:-}" base
  if [ -n "$configured" ]; then printf '%s\n' "$configured"; return 0; fi
  case "$forge" in
    github) [ -z "${GH_CONFIG_DIR:-}" ] || { printf '%s\n' "$GH_CONFIG_DIR"; return 0; } ;;
    gitlab) [ -z "${GLAB_CONFIG_DIR:-}" ] || { printf '%s\n' "$GLAB_CONFIG_DIR"; return 0; } ;;
    *) return 1 ;;
  esac
  base="${XDG_CONFIG_HOME:-}"
  [ -n "$base" ] || base="$(_bf_forge_user_home)/.config" || return 1
  case "$forge" in
    github) printf '%s/gh\n' "$base" ;;
    gitlab) printf '%s/glab-cli\n' "$base" ;;
  esac
}

bf_forge_env_apply() {
  local forge="$1" configured="${2:-}" file="${3:-}" dir
  if dir="$(bf_forge_cli_config_dir "$forge" "$configured")"; then
    case "$forge" in
      github) export GH_CONFIG_DIR="$dir" ;;
      gitlab) export GLAB_CONFIG_DIR="$dir" ;;
    esac
  fi
  bf_forge_env_load "$file"
}
