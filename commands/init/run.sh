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
[ "${#BF_ARGS[@]}" -eq 0 ] || bad "unknown argument: ${BF_ARGS[0]}"

ask() {
  local prompt="$1" fallback="$2" reply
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

city="$(ask 'New city directory' "${BULLETFARM_CITY_DIR:-}")"
city="$(directory "$city")"
[[ "$(basename "$city")" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || bad "city directory name must use letters, digits, - or _"
[ ! -e "$city/city.toml" ] || bad "$city already contains a city"
if [ -d "$city" ] && [ -n "$(ls -A "$city")" ]; then
  bad "choose an empty directory for the new city"
fi
rig="$(ask 'Rig repository directory' "${BULLETFARM_RIG_DIR:-}")"
rig="$(directory "$rig")"
root="$(git -C "$rig" rev-parse --show-toplevel 2>/dev/null)" || bad "expected a Git working tree: $rig"
rig="$(directory "$root")"
case "$city/" in "$rig/"*) bad "city must be outside the rig" ;; esac
case "$rig/" in "$city/"*) bad "rig must be outside the city" ;; esac
name="$(ask 'Rig name' "${BULLETFARM_RIG:-$(basename "$rig")}")"
[[ "$name" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]] || bad "invalid rig name: $name"

default_branch="$(git -C "$rig" symbolic-ref -q --short refs/remotes/origin/HEAD || true)"
default_branch="${default_branch#origin/}"
if [ -z "$default_branch" ]; then
  default_branch="$(git -C "$rig" symbolic-ref -q --short HEAD || true)"
fi
branch="$(ask 'Default branch' "${default_branch:-main}")"
git check-ref-format --branch "$branch" >/dev/null && [[ "$branch" != @\{* ]] || bad "invalid branch: $branch"
base="$(ask 'Worktree base' "$city/worktrees/$name")"
base="$(directory "$base")"
case "$base/" in "$rig/"*) bad "worktree base must be outside the rig" ;; esac
forge="$(ask 'Forge (github or gitlab)' github)"
case "$forge" in github|gitlab) ;; *) bad "expected github or gitlab" ;; esac
repo="$(ask 'Repository (namespace/project)' '')"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)+$ ]] || bad "invalid repository: $repo"
case "/$repo/" in */../*|*/./*) bad "invalid repository: $repo" ;; esac
case "$forge:$repo" in github:*/*/*) bad "GitHub repositories use owner/name" ;; esac
harness="$(ask "Default harness ($BF_HARNESSES)" claude)"
bf_harness_valid "$harness" || bad "unknown harness: $harness"
mode="$(ask 'Run mode (manual or automatic)' manual)"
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
answer="$(ask 'Create this city and bind the rig?' no)"
case "$answer" in y|Y|yes|YES|Yes) ;; *) bf_err "init cancelled"; exit 1 ;; esac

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
"$PACK_DIR/city/create.sh" --city "$city" --rig-name "$name" --rig-path "$rig" --harness "$harness"
