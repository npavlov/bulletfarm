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

# bf_worktree_run RIG BASE RUN DEFAULT_BRANCH
bf_worktree_run() {
  [ "$#" -eq 4 ] || { bf_err 'usage: bf_worktree_run RIG BASE RUN DEFAULT_BRANCH'; return 2; }
  local rig="$1" base="$2" run="$3" default="$4" target commit branch
  _bf_worktree_id "$run" || return 2
  git check-ref-format "refs/heads/$default" || { bf_err "worktree: invalid default branch"; return 2; }
  branch="bulletfarm/run-$run"
  target="$(_bf_worktree_path "$rig" "$base" "$run/run")" || return 1
  if _bf_worktree_owned "$rig" "$target" "$branch"; then printf '%s\n' "$target"; return 0; fi
  git -C "$rig" fetch --no-tags --no-write-fetch-head origin \
    "+refs/heads/$default:refs/remotes/origin/$default" >&2 || return 1
  commit="$(git -C "$rig" rev-parse --verify "refs/remotes/origin/$default^{commit}")" || return 1
  _bf_worktree_add "$rig" "$target" "$branch" "$commit"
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
  _bf_worktree_add "$rig" "$target" "$branch" "$commit"
}
