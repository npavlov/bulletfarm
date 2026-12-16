# shellcheck shell=bash
# Pipeline helpers. Each success prints the absolute assigned worktree path.
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

_bf_worktree_id() {
  [[ "$1" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { bf_err "worktree: invalid id: $1"; return 2; }
}

# Resolve existing path components before creating anything in the base. A
# symlink to the rig (including through an intermediate directory) is inside it.
_bf_worktree_path() {
  ruby --disable-gems -e '
    rig, base, relative = ARGV
    abort "worktree: expected an absolute worktree base" unless base.start_with?("/")
    root = File.realpath(rig)
    def resolve(path)
      return File.realpath(path) if File.exist?(path) || File.symlink?(path)
      File.join(resolve(File.dirname(path)), File.basename(path))
    end
    base = resolve(File.expand_path(base))
    target = File.join(base, relative)
    abort "worktree: base is inside the rig" if base == root || base.start_with?(root + "/")
    abort "worktree: unexpected symlink in assigned path" unless resolve(target) == target
    puts target
  ' "$1" "$2" "$3"
}

_bf_worktree_owned() {
  local rig="$1" dir="$2" branch="$3" common mine top
  [ -d "$dir" ] || return 1
  top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || return 1
  [ "$(cd "$top" && pwd -P)" = "$dir" ] || return 1
  [ "$(git -C "$dir" symbolic-ref -q HEAD)" = "refs/heads/$branch" ] || return 1
  common="$(git -C "$rig" rev-parse --path-format=absolute --git-common-dir)" || return 1
  mine="$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir)" || return 1
  [ "$(cd "$common" && pwd -P)" = "$(cd "$mine" && pwd -P)" ]
}

_bf_worktree_add() {
  local rig="$1" target="$2" branch="$3" commit="$4"
  mkdir -p "$(dirname "$target")" || return 1
  if ! git -C "$rig" worktree add --no-track -b "$branch" "$target" "$commit" >&2; then
    # Another worker may have created the same assignment in the meantime.
    _bf_worktree_owned "$rig" "$target" "$branch" || return 1
  fi
  printf '%s\n' "$target"
}

# _bf_worktree_restore RIG TARGET BRANCH COMMIT — as _bf_worktree_add, for a run
# or unit whose BRANCH may have lost its checkout (its city was removed, or the
# directory was cleaned up): the branch is checked out again at its own tip, so
# no commit is lost. One unrelated to COMMIT, or still checked out elsewhere, is
# refused.
_bf_worktree_restore() {
  local rig="$1" target="$2" branch="$3" commit="$4"
  if ! git -C "$rig" show-ref --verify --quiet "refs/heads/$branch"; then
    _bf_worktree_add "$@"
    return
  fi
  git -C "$rig" merge-base --is-ancestor "$commit" "refs/heads/$branch" ||
    git -C "$rig" merge-base --is-ancestor "refs/heads/$branch" "$commit" || {
      bf_err "worktree: existing branch $branch is unrelated to $commit"
      return 1
    }
  mkdir -p "$(dirname "$target")" || return 1
  # git refuses a branch registered at a directory that no longer exists.
  git -C "$rig" worktree prune || return 1
  git -C "$rig" worktree add "$target" "$branch" >&2 || _bf_worktree_owned "$rig" "$target" "$branch" || return 1
  printf '%s\n' "$target"
}

# bf_worktree_run RIG BASE RUN DEFAULT_BRANCH START_COMMIT
# START_COMMIT is immutable run provenance, recorded by dispatch before this
# helper runs. Never replace it with the target branch's later position.
bf_worktree_run() {
  [ "$#" -eq 5 ] || { bf_err 'usage: bf_worktree_run RIG BASE RUN DEFAULT_BRANCH START_COMMIT'; return 2; }
  local rig="$1" base="$2" run="$3" default="$4" commit="$5" target branch head
  _bf_worktree_id "$run" || return 2
  git check-ref-format "refs/heads/$default" || { bf_err "worktree: invalid default branch"; return 2; }
  [[ "$commit" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]] || { bf_err "worktree: invalid starting commit"; return 2; }
  commit="$(git -C "$rig" rev-parse --verify "$commit^{commit}")" || return 1
  branch="bulletfarm/run-$run"
  target="$(_bf_worktree_path "$rig" "$base" "$run/run")" || return 1
  if _bf_worktree_owned "$rig" "$target" "$branch"; then
    head="$(git -C "$target" rev-parse --verify 'HEAD^{commit}')" || return 1
    git -C "$target" merge-base --is-ancestor "$commit" "$head" || {
      bf_err "worktree: run $run does not contain its recorded starting commit"
      return 1
    }
    printf '%s\n' "$target"
    return 0
  fi
  _bf_worktree_restore "$rig" "$target" "$branch" "$commit"
}

# bf_worktree_unit RIG BASE RUN UNIT
bf_worktree_unit() {
  [ "$#" -eq 4 ] || { bf_err 'usage: bf_worktree_unit RIG BASE RUN UNIT'; return 2; }
  local rig="$1" base="$2" run="$3" unit="$4" parent target branch commit
  _bf_worktree_id "$run" && _bf_worktree_id "$unit" || return 2
  parent="$(_bf_worktree_path "$rig" "$base" "$run/run")" || return 1
  _bf_worktree_owned "$rig" "$parent" "bulletfarm/run-$run" || { bf_err "worktree: missing run $run"; return 1; }
  target="$(_bf_worktree_path "$rig" "$base" "$run/units/$unit")" || return 1
  branch="bulletfarm/unit-$run/$unit"
  if _bf_worktree_owned "$rig" "$target" "$branch"; then printf '%s\n' "$target"; return 0; fi
  commit="$(git -C "$parent" rev-parse --verify 'HEAD^{commit}')" || return 1
  _bf_worktree_restore "$rig" "$target" "$branch" "$commit"
}

# bf_worktree_kept_reason RIG TARGET BRANCH
# Whether removing an owned checkout would lose work. Returns 0 when it would
# not; 1 with the reason on stdout when cleanup must keep it (local files, a
# tip with no remote copy); 2 when git cannot tell. Read-only: stale cleanup
# lists the same reason before anything is removed.
bf_worktree_kept_reason() {
  local rig="$1" target="$2" branch="$3" changes tip saved
  changes="$(git -C "$target" status --porcelain --untracked-files=all --ignored=matching --ignore-submodules=none)" || return 2
  if [ -n "$changes" ]; then
    printf 'local files remain at %s; archive or commit them and retry\n' "$target"
    return 1
  fi
  tip="$(git -C "$target" rev-parse HEAD)" || return 2
  saved="$(git -C "$rig" for-each-ref --count=1 --format='%(refname)' --contains "$tip" refs/remotes/origin/)" || return 2
  if [ -z "$saved" ]; then
    printf 'the tip of %s has no recorded remote copy; publish or archive your work before cleanup\n' "$branch"
    return 1
  fi
}

# bf_worktree_remove RIG BASE RUN [UNIT]
# Shared by abort, harvest and stale-assignment cleanup. Operators may first
# archive or publish retained work, then retry the same cleanup. A checkout
# that is already gone (its city was lost) has nothing to clean but git's
# record of it and the branch: returns 3 when the branch is kept, because its
# commits are on no origin branch.
bf_worktree_remove() {
  if [ "$#" -lt 3 ] || [ "$#" -gt 4 ]; then bf_err 'usage: bf_worktree_remove RIG BASE RUN [UNIT]'; return 2; fi
  local rig="$1" base="$2" run="$3" unit="${4:-}" rel branch target tip
  _bf_worktree_id "$run" || return 2
  if [ "$#" -eq 4 ]; then
    _bf_worktree_id "$unit" || return 2
    rel="$run/units/$unit"; branch="bulletfarm/unit-$run/$unit"
  else
    rel="$run/run"; branch="bulletfarm/run-$run"
  fi
  target="$(_bf_worktree_path "$rig" "$base" "$rel")" || return 1
  if [ ! -e "$target" ]; then
    tip="$(git -C "$rig" rev-parse -q --verify "refs/heads/$branch^{commit}")" || return 0
    # Forgets only worktrees whose directory is gone and that are not locked.
    git -C "$rig" worktree prune || return 1
    if git -C "$rig" worktree list --porcelain | grep -Fxq "branch refs/heads/$branch"; then
      bf_err "worktree: $branch is checked out somewhere else than $target"
      return 1
    fi
    if [ -z "$(git -C "$rig" for-each-ref --count=1 --format='%(refname)' --contains "$tip" refs/remotes/origin/)" ]; then
      bf_err "worktree: the checkout $target is gone; kept branch $branch, whose commits are not on origin"
      return 3
    fi
    git -C "$rig" update-ref -d "refs/heads/$branch" "$tip"
    return
  fi
  _bf_worktree_owned "$rig" "$target" "$branch" || { bf_err "worktree: unexpected checkout at $target"; return 1; }
  if [ -z "$unit" ]; then
    local child
    for child in "$(dirname "$target")"/units/*; do
      [ ! -e "$child" ] || { bf_err "worktree: remove the assigned units before run $run"; return 1; }
    done
  fi
  local reason kept=0
  reason="$(bf_worktree_kept_reason "$rig" "$target" "$branch")" || kept=$?
  case "$kept" in 0) ;; 1) bf_err "worktree: $reason"; return 1 ;; *) return 1 ;; esac
  tip="$(git -C "$target" rev-parse HEAD)" || return 1
  git -C "$rig" worktree remove "$target" || return 1
  # Delete only the ref at the commit just verified on the remote-tracking
  # branch. A concurrent advance retains the branch.
  git -C "$rig" update-ref -d "refs/heads/$branch" "$tip"
}

# Internal verification used both after a clean merge and by the gc gate
# after resolving a conflict. Only verification commands from the profile run.
BF_WORKTREE_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
bf_worktree_check_merge() (
  local city="$1" rig_name="$2" rig="$3" dir="$4" branch="$5" ours="$6" theirs="$7"
  _bf_worktree_owned "$rig" "$dir" "$branch" || return 1
  cd "$dir" || return 1
  if git rev-parse --verify -q MERGE_HEAD >/dev/null || ! git diff --quiet || ! git diff --cached --quiet; then
    bf_err 'worktree: unfinished merge or uncommitted changes'; return 1
  fi
  git merge-base --is-ancestor "$ours" HEAD && git merge-base --is-ancestor "$theirs" HEAD || return 1
  . "$BF_WORKTREE_LIB/profile.sh"
  bf_profile_checks run-checks "$city" "$rig_name" "$dir" >/dev/null
)

# bf_worktree_update CITY RIG_NAME RIG BASE RUN DEFAULT_BRANCH STEP_BEAD FLOW
# STEP_BEAD is the caller's stable gc work item for this update. gc owns the
# conflict step and gates. An interrupted dispatch can reuse the attachment.
bf_worktree_update() (
  [ "$#" -eq 8 ] || { bf_err 'usage: bf_worktree_update CITY RIG_NAME RIG BASE RUN DEFAULT_BRANCH STEP_BEAD FLOW'; return 2; }
  local city="$1" rig_name="$2" rig="$3" base="$4" run="$5" default="$6" step="$7" flow="$8"
  local dir branch ours theirs resolver gate_dir gate tmp changes
  _bf_worktree_id "$run" || return 2
  [[ "$step" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { bf_err "worktree: invalid step bead"; return 2; }
  city="$(cd "$city" && pwd -P)" || return 1
  git check-ref-format "refs/heads/$default" || return 2
  case "$flow" in full) resolver=integrator ;; direct) resolver=solo ;; *) bf_err 'worktree: expected full or direct'; return 2 ;; esac
  dir="$(_bf_worktree_path "$rig" "$base" "$run/run")" || return 1
  branch="bulletfarm/run-$run"
  _bf_worktree_owned "$rig" "$dir" "$branch" || return 1
  ours="$(git -C "$dir" rev-parse HEAD)" || return 1
  if ! theirs="$(git -C "$dir" rev-parse -q --verify MERGE_HEAD)"; then
    changes="$(git -C "$dir" status --porcelain)" || return 1
    [ -z "$changes" ] || { bf_err 'worktree: commit or archive local changes before updating'; return 1; }
    git -C "$dir" fetch --no-tags --no-write-fetch-head origin \
      "+refs/heads/$default:refs/remotes/origin/$default" >&2 || return 1
    theirs="$(git -C "$dir" rev-parse --verify "refs/remotes/origin/$default^{commit}")" || return 1
    if git -C "$dir" merge --no-edit "$theirs" >&2; then
      bf_worktree_check_merge "$city" "$rig_name" "$rig" "$dir" "$branch" "$ours" "$theirs"
      return
    fi
    git -C "$dir" rev-parse -q --verify MERGE_HEAD >/dev/null || return 1
  elif [ "$theirs" != "$(git -C "$dir" rev-parse --verify "refs/remotes/origin/$default^{commit}")" ]; then
    bf_err "worktree: a different merge is already in progress"
    return 1
  fi
  # gc exec checks must reside inside the city. Each step gets its own
  # script with fixed, shell-quoted arguments, safe even for paths with spaces.
  gate_dir="$city/.gc/bulletfarm/merge-gates"
  mkdir -p "$gate_dir" || return 1
  gate="$gate_dir/$step-$theirs.sh"
  tmp="$(mktemp "$gate_dir/.check.XXXXXX")" || return 1
  trap 'rm -f "$tmp"' EXIT
  {
    printf '#!/bin/bash\n. %q\n' "$(bf_installed_path "$BF_WORKTREE_LIB/worktree.sh")"
    printf 'bf_worktree_check_merge %q %q %q %q %q %q %q\n' "$city" "$rig_name" "$rig" "$dir" "$branch" "$ours" "$theirs"
  } > "$tmp" && chmod 700 "$tmp" && mv -f "$tmp" "$gate" || return 1
  "${GC_BIN:-gc}" --city "$city" --rig "$rig_name" formula cook bulletfarm-update --attach "$step" \
    --var "worktree=$dir" --var "run_id=$run" --var "target=$theirs" \
    --var "resolver=$rig_name/bulletfarm.$resolver" --var "gate=$gate" --json
)
