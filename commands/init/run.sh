#!/usr/bin/env bash
# Collect the answers for the first rig, then create the city once approved.
set -euo pipefail
PACK_DIR="${GC_PACK_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
. "$PACK_DIR/lib/cli.sh"
. "$PACK_DIR/lib/tiers.sh"

bf_cli_parse "$@" || exit 2
[ "$BF_HELP" -eq 0 ] || { cat "$PACK_DIR/commands/init/help.md"; exit 0; }
bad() { bf_err "init: $*"; exit 2; }
[ "$BF_JSON" -eq 0 ] || bad "--json is unavailable"
city_input="${BULLETFARM_CITY_DIR:-${GC_CITY_PATH:-${GC_CITY:-}}}"
rig_input="${BULLETFARM_RIG_DIR:-}"
name_input="${BULLETFARM_RIG:-}"
branch_input="${BULLETFARM_DEFAULT_BRANCH:-}"
base_input="${BULLETFARM_WORKTREE_BASE:-}"
forge_input="${BULLETFARM_FORGE:-github}"
repo_input="${BULLETFARM_FORGE_REPO:-}"
harness_input="${BULLETFARM_HARNESS:-claude}"
mode_input="${BULLETFARM_RUN_MODE:-manual}"
noninteractive="${BULLETFARM_INIT_YES:-0}"

set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
while [ $# -gt 0 ]; do
  opt="${1%%=*}"
  case "$opt" in
    --yes|--non-interactive)
      [ "$opt" = "$1" ] || bad "$opt takes no value"
      noninteractive=1; shift; continue ;;
    --rig-path|--rig-name|--default-branch|--worktree-base|--forge|--repo|--harness|--mode) ;;
    *) bad "unknown argument: $1" ;;
  esac
  case "$1" in
    *=*) value="${1#*=}" ;;
    *) shift; value="${1:-}" ;;
  esac
  case "$value" in ''|--*) bad "$opt needs a value" ;; esac
  case "$opt" in
    --rig-path) rig_input="$value" ;;
    --rig-name) name_input="$value" ;;
    --default-branch) branch_input="$value" ;;
    --worktree-base) base_input="$value" ;;
    --forge) forge_input="$value" ;;
    --repo) repo_input="$value" ;;
    --harness) harness_input="$value" ;;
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

city="$(ask 'New city directory' "$city_input")"
city="$(directory "$city")"
[[ "$(basename "$city")" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || bad "city directory name must use letters, digits, - or _"
[ ! -e "$city/city.toml" ] || bad "$city already contains a city"
if [ -d "$city" ] && [ -n "$(ls -A "$city")" ]; then
  bad "choose an empty directory for the new city"
fi
rig="$(ask 'Rig repository directory' "$rig_input")"
rig="$(directory "$rig")"
root="$(git -C "$rig" rev-parse --show-toplevel 2>/dev/null)" || bad "expected a Git working tree: $rig"
rig="$(directory "$root")"
case "$city/" in "$rig/"*) bad "city must be outside the rig" ;; esac
case "$rig/" in "$city/"*) bad "rig must be outside the city" ;; esac
name="$(ask 'Rig name' "${name_input:-$(basename "$rig")}")"
[[ "$name" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]] || bad "invalid rig name: $name"

default_branch="$(git -C "$rig" symbolic-ref -q --short refs/remotes/origin/HEAD || true)"
default_branch="${default_branch#origin/}"
if [ -z "$default_branch" ]; then
  default_branch="$(git -C "$rig" symbolic-ref -q --short HEAD || true)"
fi
branch="$(ask 'Default branch' "${branch_input:-${default_branch:-main}}")"
git check-ref-format --branch "$branch" >/dev/null && [[ "$branch" != @\{* ]] || bad "invalid branch: $branch"
base="$(ask 'Worktree base' "${base_input:-$city/worktrees/$name}")"
base="$(directory "$base")"
case "$base/" in "$rig/"*) bad "worktree base must be outside the rig" ;; esac
forge="$(ask 'Forge (github or gitlab)' "$forge_input")"
case "$forge" in github|gitlab) ;; *) bad "expected github or gitlab" ;; esac
repo="$(ask 'Repository (namespace/project)' "$repo_input")"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)+$ ]] || bad "invalid repository: $repo"
case "/$repo/" in */../*|*/./*) bad "invalid repository: $repo" ;; esac
case "$forge:$repo" in github:*/*/*) bad "GitHub repositories use owner/name" ;; esac
harness="$(ask "Default harness ($BF_HARNESSES)" "$harness_input")"
bf_harness_valid "$harness" || bad "unknown harness: $harness"
mode="$(ask 'Run mode (manual or automatic)' "$mode_input")"
case "$mode" in manual|automatic) ;; *) bad "expected manual or automatic" ;; esac

cat <<SUMMARY
City:           $city
Rig:            $name ($rig)
Default branch: $branch
Worktree base:  $base
Forge:          $forge
Repository:     $repo
Harness:        $harness
Run mode:       $mode
SUMMARY
if [ "$noninteractive" -eq 0 ]; then
  answer="$(ask 'Create this city and bind the rig?' no)"
  case "$answer" in y|Y|yes|YES|Yes) ;; *) bf_err "init cancelled"; exit 1 ;; esac
fi

# Only one setup may write a given city's settings and stores at a time.
mkdir -p "$city"
lock="$city/.bulletfarm-init.lock"
mkdir "$lock" || { bf_err "another setup holds $lock"; exit 1; }
tmp=""
cleanup() {
  [ -z "$tmp" ] || rm -f "$tmp"
  rmdir "$lock"
}
trap cleanup EXIT
[ ! -e "$city/city.toml" ] || bad "$city already contains a city"
mkdir -p "$city/.gc"
settings="$city/.gc/bulletfarm.conf"
tmp="$(mktemp "$city/.gc/bulletfarm.conf.XXXXXX")"
git config --file "$tmp" "rig.$name.defaultBranch" "$branch"
git config --file "$tmp" "rig.$name.worktreeBase" "$base"
git config --file "$tmp" "rig.$name.forge" "$forge"
git config --file "$tmp" "rig.$name.repository" "$repo"
git config --file "$tmp" "rig.$name.runMode" "$mode"
mv -f "$tmp" "$settings"
"$PACK_DIR/city/create.sh" --city "$city" --rig-name "$name" --rig-path "$rig" --harness "$harness" --default-branch "$branch" --preflight
