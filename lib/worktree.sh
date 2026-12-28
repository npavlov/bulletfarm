# shellcheck shell=bash
# Pipeline helpers. Each success prints the absolute assigned worktree path.
_bf_worktree_lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$_bf_worktree_lib/common.sh"
. "$_bf_worktree_lib/beads.sh"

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
  _bf_worktree_ready "$target"
}

# _bf_worktree_ready TARGET — print an assigned checkout's path once the
# project's own .beads/ is out of it. Also for one an interrupted call left.
_bf_worktree_ready() {
  bf_checkout_hide_beads "$1" || return 1
  printf '%s\n' "$1"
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
  _bf_worktree_ready "$target"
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
    _bf_worktree_ready "$target"
    return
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
  if _bf_worktree_owned "$rig" "$target" "$branch"; then _bf_worktree_ready "$target"; return; fi
  commit="$(git -C "$parent" rev-parse --verify 'HEAD^{commit}')" || return 1
  _bf_worktree_restore "$rig" "$target" "$branch" "$commit"
}

# The first paths of git's short status on stdin, for a message.
_bf_worktree_names() {
  awk 'NR <= 5 { printf "%s%s", (NR > 1 ? ", " : ""), substr($0, 4) } END { if (NR > 5) printf " and %d more", NR - 5 }'
}

# bf_worktree_unit_needs RIG BASE RUN UNIT RESTART HEAD... — bring the verified
# heads of the units UNIT needs into its branch before its agent starts. Prints
# `ready TIP`, or `conflict` and the paths two needed units disagree on, one per
# line. A conflicting merge stays open in the checkout for a person, who commits
# the resolution there; RESTART=1 drops a merge an interrupted call left open.
bf_worktree_unit_needs() {
  [ "$#" -ge 6 ] || { bf_err 'usage: bf_worktree_unit_needs RIG BASE RUN UNIT RESTART HEAD...'; return 2; }
  local rig="$1" base="$2" run="$3" unit="$4" restart="$5" dir head dirty
  shift 5
  dir="$(bf_worktree_unit "$rig" "$base" "$run" "$unit")" || return 1
  if git -C "$dir" rev-parse -q --verify MERGE_HEAD >/dev/null; then
    if [ "$restart" != 1 ]; then _bf_worktree_conflict "$dir"; return; fi
    git -C "$dir" merge --abort || return 1
  fi
  dirty="$(git -C "$dir" status --porcelain --untracked-files=all)" || return 1
  [ -z "$dirty" ] || { bf_err "worktree: commit or remove the local changes in $dir"; return 1; }
  for head in "$@"; do
    git -C "$dir" merge-base --is-ancestor "$head" HEAD && continue
    git -C "$dir" -c user.name='Bullet Farm' -c user.email=noreply@users.noreply.github.com \
      merge --ff --no-verify -m "Merge verified units $unit needs into bulletfarm/unit-$run/$unit" "$head" >&2 && continue
    git -C "$dir" rev-parse -q --verify MERGE_HEAD >/dev/null || return 1
    _bf_worktree_conflict "$dir"
    return
  done
  head="$(git -C "$dir" rev-parse --verify 'HEAD^{commit}')" || return 1
  printf 'ready %s\n' "$head"
}

_bf_worktree_conflict() {
  printf 'conflict\n'
  git -C "$1" -c core.quotePath=false diff --name-only --diff-filter=U
}

# bf_worktree_kept_reason RIG TARGET BRANCH
# Whether removing an owned checkout would lose work. Returns 0 when it would
# not; 1 with the reason on stdout when cleanup must keep it (local files,
# ignored files of unknown origin, a tip with no remote copy); 2 when git
# cannot tell. Read-only: stale cleanup lists the same reason before anything
# is removed.
bf_worktree_kept_reason() {
  local rig="$1" target="$2" branch="$3" changes tip saved
  changes="$(git -C "$target" status --porcelain --untracked-files=all --ignore-submodules=none)" || return 2
  if [ -n "$changes" ]; then
    printf 'local files remain at %s: %s; archive or commit them and retry\n' "$target" "$(_bf_worktree_names <<< "$changes")"
    return 1
  fi
  # Ignored files the profile's own commands produced can be produced again.
  changes="$(ruby --disable-gems "$_bf_worktree_lib/produced-files.rb" unknown "$target")" || return 2
  if [ -n "$changes" ]; then
    printf 'ignored files that no recorded profile command produced remain at %s: %s; archive or delete them and retry\n' "$target" "$changes"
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

# bf_worktree_update RIG BASE RUN PUBLISHED TARGET
# Merge the commit TARGET, the run's target branch as fetched, into the run
# checkout at its PUBLISHED commit. Prints what the checkout holds now:
#
#   current   PUBLISHED already contains TARGET; nothing was changed
#   merged    a merge commit of both, no check has run on it yet
#   conflict  the merge is in progress with conflicting paths
#
# Repeating it after an interruption continues the same merge. The gate of the
# step that publishes the result (lib/pipeline-final.rb) runs every check.
bf_worktree_update() {
  [ "$#" -eq 5 ] || { bf_err 'usage: bf_worktree_update RIG BASE RUN PUBLISHED TARGET'; return 2; }
  local rig="$1" base="$2" run="$3" published="$4" target="$5" dir branch head merging dirty
  _bf_worktree_id "$run" || return 2
  dir="$(_bf_worktree_path "$rig" "$base" "$run/run")" || return 1
  branch="bulletfarm/run-$run"
  _bf_worktree_owned "$rig" "$dir" "$branch" || { bf_err "worktree: missing run $run"; return 1; }
  head="$(git -C "$dir" rev-parse --verify 'HEAD^{commit}')" || return 1
  if merging="$(git -C "$dir" rev-parse -q --verify MERGE_HEAD)"; then
    [ "$merging" = "$target" ] && [ "$head" = "$published" ] ||
      { bf_err 'worktree: a different merge is already in progress'; return 1; }
    printf 'conflict\n'; return 0
  fi
  dirty="$(git -C "$dir" status --porcelain --untracked-files=all)" || return 1
  [ -z "$dirty" ] || { bf_err 'worktree: commit or archive local changes before updating'; return 1; }
  if [ "$head" != "$published" ]; then
    git -C "$dir" merge-base --is-ancestor "$published" "$head" && git -C "$dir" merge-base --is-ancestor "$target" "$head" ||
      { bf_err "worktree: run $run is not at its published commit"; return 1; }
    printf 'merged\n'; return 0
  fi
  if git -C "$dir" merge-base --is-ancestor "$target" "$head"; then printf 'current\n'; return 0; fi
  # The project's commit hooks stay out, as for every commit Bullet Farm makes
  # itself: the gate checks the result.
  if git -C "$dir" -c user.name='Bullet Farm' -c user.email=noreply@users.noreply.github.com \
      merge --no-ff --no-verify -m "Merge the target branch into $branch" "$target" >&2; then
    printf 'merged\n'; return 0
  fi
  git -C "$dir" rev-parse -q --verify MERGE_HEAD >/dev/null || return 1
  printf 'conflict\n'
}

# bf_worktree_update_undo RIG BASE RUN PUBLISHED
# Put the checkout back at PUBLISHED after bf_worktree_update, before anyone
# worked on the merge. Only a checkout that function found clean reaches this.
bf_worktree_update_undo() {
  [ "$#" -eq 4 ] || { bf_err 'usage: bf_worktree_update_undo RIG BASE RUN PUBLISHED'; return 2; }
  local rig="$1" base="$2" run="$3" published="$4" dir
  dir="$(_bf_worktree_path "$rig" "$base" "$run/run")" || return 1
  _bf_worktree_owned "$rig" "$dir" "bulletfarm/run-$run" || return 1
  git -C "$dir" merge --abort 2>/dev/null || true
  git -C "$dir" reset -q --hard "$published"
}

# bf_worktree_set_back RIG BASE RUN PUBLISHED SAVE [UNIT]
# Put the checkout an aborted round worked in back at the run's PUBLISHED
# commit, ready for another round. Nothing is lost: commits and uncommitted
# files the published revision does not hold are first kept on the branch SAVE
# (or SAVE-2, SAVE-3...), whose name is printed. Ignored files stay where they
# are. A unit without work of its own is left alone, and so is a run checkout
# whose branch on origin a person has moved. Returns 1, with the reason, when
# the checkout could not be put back; its work is then still in it or on SAVE.
bf_worktree_set_back() {
  if [ "$#" -lt 5 ] || [ "$#" -gt 6 ]; then bf_err 'usage: bf_worktree_set_back RIG BASE RUN PUBLISHED SAVE [UNIT]'; return 2; fi
  local rig="$1" base="$2" run="$3" published="$4" save="$5" unit="${6:-}" rel branch target tip work changes="" merging="" origin name n=1
  _bf_worktree_id "$run" || return 2
  if [ -n "$unit" ]; then
    _bf_worktree_id "$unit" || return 2
    rel="$run/units/$unit"; branch="bulletfarm/unit-$run/$unit"
  else
    rel="$run/run"; branch="bulletfarm/run-$run"
  fi
  target="$(_bf_worktree_path "$rig" "$base" "$rel")" || return 1
  if [ -e "$target" ]; then
    _bf_worktree_owned "$rig" "$target" "$branch" || { bf_err "worktree: unexpected checkout at $target"; return 1; }
    changes="$(git -C "$target" status --porcelain --untracked-files=all)" || return 1
    merging="$(git -C "$target" rev-parse -q --verify MERGE_HEAD)" || merging=""
  fi
  tip="$(git -C "$rig" rev-parse -q --verify "refs/heads/$branch^{commit}")" || return 0
  if [ -z "$changes$merging" ]; then
    [ "$tip" != "$published" ] || return 0
    [ -z "$unit" ] || ! git -C "$rig" merge-base --is-ancestor "$tip" "$published" || return 0
  fi
  if [ -z "$unit" ]; then
    origin="$(git -C "$rig" rev-parse -q --verify "refs/remotes/origin/$branch")" || origin="$published"
    if [ "$origin" != "$published" ]; then
      bf_err "worktree: $branch on origin has moved past the published revision; left $target as it is"
      return 1
    fi
  fi
  work="$tip"
  if [ -n "$changes$merging" ]; then
    work="$(_bf_worktree_snapshot "$target" "$tip" "$merging")" || { bf_err "worktree: could not save the changes in $target"; return 1; }
  fi
  if ! git -C "$rig" merge-base --is-ancestor "$work" "$published"; then
    name="$save"
    while git -C "$rig" show-ref --verify --quiet "refs/heads/$name"; do
      # A repeated abort finds the work it saved before.
      if git -C "$rig" merge-base --is-ancestor "$tip" "refs/heads/$name" &&
          [ "$(git -C "$rig" rev-parse "refs/heads/$name^{tree}")" = "$(git -C "$rig" rev-parse "$work^{tree}")" ]; then break; fi
      n=$((n + 1)); name="$save-$n"
    done
    git -C "$rig" show-ref --verify --quiet "refs/heads/$name" ||
      git -C "$rig" update-ref "refs/heads/$name" "$work" '' || return 1
    printf '%s\n' "$name"
  fi
  if [ ! -e "$target" ]; then
    git -C "$rig" worktree prune && ! git -C "$rig" worktree list --porcelain | grep -Fxq "branch refs/heads/$branch" ||
      { bf_err "worktree: $branch is checked out somewhere else than $target"; return 1; }
    git -C "$rig" update-ref "refs/heads/$branch" "$published" "$tip"
    return
  fi
  # Clean while the round's own ignore rules apply: exactly the files the
  # snapshot holds go. Then move, unless an ignored file is in the way.
  git -C "$target" reset -q --hard && git -C "$target" clean -qfd &&
    git -C "$target" -c core.hooksPath=/dev/null checkout -q --no-overwrite-ignore -B "$branch" "$published" >&2 ||
    { bf_err "worktree: could not put $target back at the published revision"; return 1; }
  changes="$(git -C "$target" status --porcelain --untracked-files=all)" || return 1
  [ -z "$changes" ] || { bf_err "worktree: local files remain at $target: $(_bf_worktree_names <<< "$changes"); archive or delete them before another round"; return 1; }
}

# _bf_worktree_snapshot TARGET TIP [MERGING] — print a commit on TIP holding
# everything git does not ignore in TARGET. The checkout is not touched.
_bf_worktree_snapshot() (
  dir="$(mktemp -d "${TMPDIR:-/tmp}/bf-save.XXXXXX")" || exit 1
  trap 'rm -rf "$dir"' EXIT
  export GIT_INDEX_FILE="$dir/index"
  git -C "$1" read-tree "$2" && git -C "$1" add -A 2>/dev/null && tree="$(git -C "$1" write-tree)" || exit 1
  set -- "$1" "$2" ${3:+"$3"}
  target="$1"; shift
  parents=()
  for parent in "$@"; do parents+=(-p "$parent"); done
  git -C "$target" -c user.name='Bullet Farm' -c user.email=noreply@users.noreply.github.com \
    commit-tree "$tree" "${parents[@]}" -m 'Unfinished work of an aborted round'
)
