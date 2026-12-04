#!/usr/bin/env bash
# Validate the architect's final work plan against the confirmed rig profile.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/profile.sh"
[ "$#" -eq 6 ] || { bf_err "usage: bash lib/plan.sh json|files|inspect CITY RIG_NAME WORKTREE SPEC_DIR specialists|LEGACY_MAX_HANDS"; exit 2; }
case "$1" in json|files|inspect) ;; *) bf_err "expected json, files or inspect"; exit 2 ;; esac
profile="$(bf_profile_confirmed_json "$2" "$3" "$4")"
printf '%s\n' "$profile" | ruby --disable-gems "$here/plan.rb" "$1" "$4" "$5" "$6"
