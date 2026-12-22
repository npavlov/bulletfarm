#!/usr/bin/env bash
# Internal entry point called by the init and rig add verbs.
set -euo pipefail
PACK_DIR="${GC_PACK_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
. "$PACK_DIR/lib/rig-setup.sh"
. "$PACK_DIR/lib/rig-origin.sh"
. "$PACK_DIR/lib/forge.sh"
. "$PACK_DIR/lib/rig-dir.sh"
. "$PACK_DIR/lib/tiers.sh"
. "$PACK_DIR/lib/city-dir.sh"
. "$PACK_DIR/lib/rig-credentials.sh"
# shellcheck source=lib/agent-isolation.sh
. "$PACK_DIR/lib/agent-isolation.sh"
setup_mode="$1"
have_path=0
bad() { bf_err "$setup_mode: $*"; exit 2; }
city_input="${BULLETFARM_CITY_DIR:-${GC_CITY_PATH:-${GC_CITY:-}}}"
rig_input="${BULLETFARM_RIG_DIR:-}"
name_input="${BULLETFARM_RIG:-}"
branch_input="${BULLETFARM_DEFAULT_BRANCH:-}"
base_input="${BULLETFARM_WORKTREE_BASE:-}"
forge_input="${BULLETFARM_FORGE:-}"
host_input="${BULLETFARM_FORGE_HOST:-}"
repo_input="${BULLETFARM_FORGE_REPO:-}"
city_name="${BULLETFARM_CITY_NAME:-}"
harness_input="${BULLETFARM_HARNESS:-claude}"
mode_input="${BULLETFARM_RUN_MODE:-manual}"
noninteractive="${BULLETFARM_INIT_YES:-0}"

shift  # setup mode
while [ $# -gt 0 ]; do
  opt="${1%%=*}"
  case "$opt" in
    --yes|--non-interactive)
      [ "$opt" = "$1" ] || bad "$opt takes no value"
      noninteractive=1; shift; continue ;;
    --allow-temporary)
      [ "$opt" = "$1" ] || bad "$opt takes no value"
      export BULLETFARM_ALLOW_TEMPORARY=1; shift; continue ;;
    --city-name|--rig-path|--rig-name|--name|--default-branch|--worktree-base|--forge|--host|--repo|--harness|--mode) ;;
    *) if [ "$setup_mode" = add ] && [[ "$1" != -* ]] && [ "$have_path" -eq 0 ]; then
         rig_input="$1"; have_path=1; shift; continue
       fi
       bad "unknown argument: $1" ;;
  esac
  case "$1" in
    *=*) value="${1#*=}" ;;
    *) shift; value="${1:-}" ;;
  esac
  case "$value" in ''|--*) bad "$opt needs a value" ;; esac
  case "$opt" in
    --city-name) [ "$setup_mode" = init ] || bad "the city already has a name"
                 city_name="$value" ;;
    --rig-path) rig_input="$value" ;;
    --rig-name|--name) name_input="$value" ;;
    --default-branch) branch_input="$value" ;;
    --worktree-base) base_input="$value" ;;
    --forge) forge_input="$value" ;;
    --host) host_input="$value" ;;
    --repo) repo_input="$value" ;;
    --harness) [ "$setup_mode" = init ] || bad "the harness is configured for the city"
               harness_input="$value" ;;
    --mode) mode_input="$value" ;;
  esac
  shift
done
case "$noninteractive" in 0|1) ;; *) bad "BULLETFARM_INIT_YES must be 0 or 1" ;; esac

ask() {
  local prompt="$1" fallback="$2" reply
  if [ "$noninteractive" -eq 1 ]; then
    [ -n "$fallback" ] || bad "$prompt is required for non-interactive setup"
    printf '%s\n' "$fallback"
    return
  fi
  printf '%s%s: ' "$prompt" "${fallback:+ [$fallback]}" >&2
  IFS= read -r reply || { bf_err "init cancelled"; return 1; }
  printf '%s\n' "${reply:-$fallback}"
}

# Resolve existing ancestors, including symlinks, without creating anything.
directory() {
  local path="$1" parent leaf
  case "$path" in
    '') bad "directory is required" ;;
    '~') path="$HOME" ;;
    '~/'*) path="$HOME/${path#\~/}" ;;
  esac
  case "$path" in /*) ;; *) path="$PWD/$path" ;; esac
  if [ -d "$path" ]; then (cd -P -- "$path" && pwd -P); return; fi
  [ ! -e "$path" ] && [ ! -L "$path" ] || bad "expected a directory: $path"
  path="${path%/}"
  parent="$(directory "$(dirname "$path")")" || return
  leaf="$(basename "$path")"
  case "$leaf" in
    .) printf '%s\n' "$parent" ;;
    ..) dirname "$parent" ;;
    *) printf '%s/%s\n' "${parent%/}" "$leaf" ;;
  esac
}

if [ "$setup_mode" = init ]; then
  city="$(ask 'New city directory' "$city_input")"
  city="$(directory "$city")"
  [[ "$(basename "$city")" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || bad "city directory name must use letters, digits, - or _"
  if ! bf_setup_unfinished "$city"; then
    [ ! -e "$city/city.toml" ] || bad "$city already contains a city"
    if [ -d "$city" ] && [ -n "$(ls -A "$city")" ]; then
      bad "choose an empty directory for the new city"
    fi
  fi
  bf_refuse_temporary city "$city" || exit 2
  city_name="${city_name:-$(basename "$city")}"
  [[ "$city_name" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || bad "city name must use letters, digits, - or _"
else
  city="$(bf_city_dir)" || exit 2
  city="$(directory "$city")"
  city_name="$(bf_city_name "$city")"
fi
rig="$(ask 'Rig repository directory' "$rig_input")"
rig="$(directory "$rig")"
root="$(git -C "$rig" rev-parse --show-toplevel 2>/dev/null)" || bad "expected a Git working tree: $rig"
rig="$(directory "$root")"
bf_rig_guard "$rig" || exit 2
case "$city/" in "$rig/"*) bad "city must be outside the rig" ;; esac
case "$rig/" in "$city/"*) bad "rig must be outside the city" ;; esac
name="$(ask 'Rig name' "${name_input:-$(basename "$rig")}")"
[[ "$name" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]] || bad "invalid rig name: $name"
bf_rig_name_guard "$city_name" "$name" || {
  [ "$setup_mode" = add ] && bad "pass another name with --name"
  bad "pass another --rig-name or --city-name"
}

default_branch="$(git -C "$rig" symbolic-ref -q --short refs/remotes/origin/HEAD || true)"
default_branch="${default_branch#origin/}"
if [ -z "$default_branch" ]; then
  default_branch="$(git -C "$rig" symbolic-ref -q --short HEAD || true)"
fi
branch="$(ask 'Default branch' "${branch_input:-${default_branch:-main}}")"
git check-ref-format --branch "$branch" >/dev/null && [[ "$branch" != @\{* ]] || bad "invalid branch: $branch"
base="$(ask 'Worktree base' "${base_input:-$city/worktrees/$name}")"
base="$(directory "$base")"
case "$base/" in
  "$rig/"*) bad "worktree base must be outside the rig" ;;
  "$city/"*) ;;  # as permanent as the city itself
  *) bf_refuse_temporary "worktree base" "$base" || exit 2 ;;
esac
bf_rig_origin "$rig"
forge="$(ask 'Forge (github or gitlab)' "${forge_input:-${BF_ORIGIN_FORGE:-github}}")"
case "$forge" in github|gitlab) ;; *) bad "expected github or gitlab" ;; esac
if [ -z "$BF_ORIGIN_FORGE" ] || [ "$forge" = "$BF_ORIGIN_FORGE" ]; then
  host="${host_input:-${BF_ORIGIN_HOST:-$forge.com}}"
else
  host="${host_input:-$forge.com}"
fi
[[ "$host" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?$ ]] || bad "invalid forge hostname"
repo="$(ask 'Repository (namespace/project)' "${repo_input:-$BF_ORIGIN_REPO}")"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)+$ ]] || bad "invalid repository: $repo"
case "/$repo/" in */../*|*/./*) bad "invalid repository: $repo" ;; esac
case "$forge:$repo" in github:*/*/*) bad "GitHub repositories use owner/name" ;; esac
harness="city default"
if [ "$setup_mode" = init ]; then
  harness="$(ask "Default harness ($BF_HARNESSES)" "$harness_input")"
  bf_harness_valid "$harness" || bad "unknown harness: $harness"
fi
mode="$(ask 'Run mode (manual or automatic)' "$mode_input")"
case "$mode" in manual|automatic) ;; *) bad "expected manual or automatic" ;; esac
# gc runs gates with HOME set to the city and no terminal: record where this
# user's forge CLI keeps its login, and offer the forge CLI as the rig's own
# git credential helper for an https origin (docs/forge.md, "Push
# credentials").
cli_config="$(bf_forge_cli_config_dir "$forge" '')" || cli_config=""
login_note="${cli_config:-the forge CLI default}"
push_host="" push_helper="" push_note="the rig's git credentials"
helper="$(bf_rig_credential_helper "$forge")"
if push_host="$(bf_rig_push_url_host "$rig")" && command -v "$(printf '%s' "${helper#!}" | cut -d' ' -f1)" >/dev/null 2>&1; then
  if bf_rig_credentials_ready "$rig" "$push_host" "$forge"; then
    push_note="$helper for $push_host (already configured)"
  else
    answer="$(ask "Push to $push_host with the forge CLI's login (rig-local git credential helper, yes or no)" yes)"
    case "$answer" in y|Y|yes|YES|Yes) push_helper="$helper"; push_note="$helper for $push_host (rig-local)" ;; esac
  fi
fi
# Trusting a folder in Claude Code is the operator's consent: setup only says
# what is missing, and preflight fails until it is given.
trust_harness="$harness" trust_note=""
[ "$setup_mode" = init ] || trust_harness="$(bf_city_harness "$city")"
if [ "$trust_harness" = claude ]; then
  if bf_claude_trusts "$rig"; then trust_note="trusts this repository"; else
    trust_note="does not trust this repository yet, so agents cannot start; $(bf_claude_trust_step "$rig")"
  fi
fi

cat <<SUMMARY
City:           $city_name ($city)
Rig:            $name ($rig)
Default branch: $branch
Worktree base:  $base
Forge:          $forge ($host)
Repository:     $repo
Harness:        $harness
Run mode:       $mode
Forge login:    $login_note
Git push:       $push_note${trust_note:+
Claude Code:    $trust_note}
SUMMARY
if [ "$noninteractive" -eq 0 ]; then
  confirm='Bind this rig to the city?'
  [ "$setup_mode" = add ] || confirm='Create this city and bind the rig?'
  answer="$(ask "$confirm" no)"
  case "$answer" in y|Y|yes|YES|Yes) ;; *) bf_err "init cancelled"; exit 1 ;; esac
fi

# Check the host and repository access before modifying either checkout or creating stores.
if [ "$setup_mode" = init ] && ! bf_dolt_identity; then
  bf_err "Dolt has no author identity, so gc cannot create the city's store; run: $BF_DOLT_IDENTITY_FIX"
  exit 1
fi
bf_forge_use "$forge" "$repo" "$host"
if ! bf_forge_get_repo >/dev/null; then
  bf_err "cannot read $forge repository $repo on $host"
  exit 1
fi

# Only one setup may write a given city's settings and stores at a time.
mkdir -p "$city"
lock="$city/.bulletfarm-init.lock"
mkdir "$lock" || { bf_err "another setup holds $lock; if none is running, remove that directory"; exit 1; }
tmp=""
cleanup() {
  [ -z "$tmp" ] || rm -f "$tmp"
  rmdir "$lock"
}
trap cleanup EXIT
if [ "$setup_mode" = init ]; then
  [ ! -e "$city/city.toml" ] || bf_setup_unfinished "$city" || bad "$city already contains a city"
else
  if bf_site_rigs "$city" | cut -f1 | grep -Fxq "$name" || bf_rig_at_dir "$city" "$rig" >/dev/null; then
    bad "rig name or directory is already bound: $name ($rig)"
  fi
fi
if [ -n "$push_helper" ]; then
  bf_rig_credentials_configure "$rig" "$push_host" "$forge" || { bf_err "cannot configure the git credential helper in $rig"; exit 1; }
fi
mkdir -p "$city/.gc"
settings="$city/.gc/bulletfarm.conf"
tmp="$(mktemp "$city/.gc/bulletfarm.conf.XXXXXX")"
[ ! -f "$settings" ] || cp -f "$settings" "$tmp"
git config --file "$tmp" "rig.$name.defaultBranch" "$branch"
git config --file "$tmp" "rig.$name.worktreeBase" "$base"
git config --file "$tmp" "rig.$name.forge" "$forge"
git config --file "$tmp" "rig.$name.host" "$host"
git config --file "$tmp" "rig.$name.repository" "$repo"
git config --file "$tmp" "rig.$name.runMode" "$mode"
[ -z "$cli_config" ] || git config --file "$tmp" "rig.$name.forgeConfigDir" "$cli_config"
if [ "$setup_mode" = add ]; then
  # An automation that names no rig runs in the city's only rig. Name that rig
  # in each such order before a second rig makes it ambiguous.
  only="$(bf_site_rigs "$city" | cut -f1)"
  if [ -n "$only" ] && [ "$(printf '%s\n' "$only" | wc -l | tr -d ' ')" = 1 ] && [ -d "$city/orders" ]; then
    ruby --disable-gems "$PACK_DIR/commands/order/pin-rig.rb" "$city/orders" "$only" || {
      bf_err "could not name rig $only in the city's automations; fix the order files in $city/orders and add the rig again"
      exit 1
    }
  fi
  bf_register_rig "$city" "$name" "$rig" "$branch"
  bf_gate_path_record "$city" || exit 1
  mv -f "$tmp" "$settings"
  bf_agent_rules_write "$city" >/dev/null
  env -u BULLETFARM_FORGE -u BULLETFARM_WORKTREE_BASE "$PACK_DIR/bin/bulletfarm" --city "$city" --rig "$name" preflight --setup
  bf_setup_profile "$city" "$name" "$rig"
  exit
fi
mv -f "$tmp" "$settings"
"$PACK_DIR/city/create.sh" --city "$city" --city-name "$city_name" --rig-name "$name" --rig-path "$rig" --harness "$harness" --default-branch "$branch" --preflight
