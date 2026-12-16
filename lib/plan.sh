#!/usr/bin/env bash
# Validate the architect's final work plan against the confirmed rig profile.
# RUN names the run whose pinned profile the worktree may carry, when its
# branch does not (bf_profile_confirmed_json). DESIGN reads a candidate
# design file in place of SPEC_DIR/design.md, to check an edit before saving it.
# accepted reads the plan of an implemented design: the paths its units own
# are not checked again, since later work may have moved them.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/profile.sh"
[ "$#" -ge 6 ] && [ "$#" -le 8 ] || { bf_err "usage: bash lib/plan.sh json|files|inspect|accepted CITY RIG_NAME WORKTREE SPEC_DIR specialists|LEGACY_MAX_HANDS [RUN [DESIGN]]"; exit 2; }
case "$1" in json|files|inspect|accepted) ;; *) bf_err "expected json, files, inspect or accepted"; exit 2 ;; esac
if [ -n "${7:-}" ]; then profile="$(bf_profile_confirmed_json "$2" "$3" "$4" "$7")"
else profile="$(bf_profile_confirmed_json "$2" "$3" "$4")"; fi
printf '%s\n' "$profile" | ruby --disable-gems "$here/plan.rb" "$1" "$4" "$5" "$6" ${8:+"$8"}
