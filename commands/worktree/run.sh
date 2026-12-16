#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
. "$dir/../../lib/worktree.sh"
. "$dir/../../lib/rig-origin.sh"
. "$dir/../../lib/forge.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "$#" -ne 1 ]; then cat "$dir/help.md" >&2; exit 2; fi
action="$1"
case "$action" in list-stale) ;; clean-stale) [ "$BF_JSON" = 0 ] || { bf_err 'clean-stale does not support --json'; exit 2; } ;;
  *) cat "$dir/help.md" >&2; exit 2 ;; esac
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
rig="$BF_RIG_DIR"; base="$BF_WORKTREE_BASE"
bf_rig_forge

# A closed feature convoy is not a merged change. Only the recorded PR/MR,
# still pointing at the recorded source, target and published head, authorizes
# stale cleanup once the forge reports it merged. Anything else is not stale:
# cleanup says it is retained, which is the normal state of an open PR/MR and
# no failure.
bf_worktree_retained() {
  [ "$action" != clean-stale ] || printf 'Retained run %s: %s\n' "$1" "$2"
}
bf_worktree_change_merged() {
  local state="$1" run="$2" flow number url target head forge repo host change
  flow="$(jq -r '.metadata["bf.flow"] // empty' <<< "$state")" || return 1
  case "$flow" in full|direct) ;; *) return 0 ;; esac
  number="$(jq -r '.metadata["bf.pr_number"] // empty | tostring' <<< "$state")"
  url="$(jq -r '.metadata["bf.pr_url"] // empty' <<< "$state")"
  target="$(jq -r '.metadata["bf.target"] // empty' <<< "$state")"
  head="$(jq -r '.metadata["bf.published_head"] // empty' <<< "$state")"
  if [[ ! "$number" =~ ^[1-9][0-9]*$ ]] || [ -z "$url" ] || [ -z "$target" ] ||
      [[ ! "$head" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]]; then
    bf_worktree_retained "$run" 'its published PR/MR identity is incomplete'
    return 1
  fi
  forge="$(jq -r '.metadata["bf.forge"] // empty' <<< "$state")"
  repo="$(jq -r '.metadata["bf.forge_repo"] // empty' <<< "$state")"
  host="$(jq -r '.metadata["bf.forge_host"] // empty' <<< "$state")"
  forge="${forge:-$BF_FORGE_KIND}"
  repo="${repo:-$BF_FORGE_REPOSITORY}"
  host="${host:-$BF_FORGE_HOSTNAME}"
  bf_forge_use "$forge" "$repo" "$host"
  if ! change="$(bf_forge_get_pr "$number")"; then
    bf_worktree_retained "$run" 'forge merge state is unavailable'
    return 1
  fi
  if ! jq -e --arg url "$url" --arg source "bulletfarm/run-$run" --arg target "$target" --arg head "$head" \
      '.state=="merged" and .url==$url and .source_branch==$source and .target_branch==$target and .head_sha==$head' \
      <<< "$change" >/dev/null; then
    bf_worktree_retained "$run" 'the recorded PR/MR is not a matching merged change'
    return 1
  fi
}

gc_args=(--city "$city" --rig "$BF_RIG_NAME" bd)
closed="$("${GC_BIN:-gc}" "${gc_args[@]}" list --type convoy --status closed --limit 0 --json)" || exit 2
runs="$(printf '%s' "$closed" | jq -er 'if type != "array" then error("expected convoy array") else
  [.[] | select(.status=="closed" and .issue_type=="convoy") | .id | select(test("^[a-z0-9][a-z0-9-]*$"))] | unique | join("\n") end')" || exit 2
out="$(mktemp "${TMPDIR:-/tmp}/bf-stale.XXXXXX")" || exit 2
trap 'rm -f "$out"' EXIT
rc=0
while IFS= read -r run; do
  [ -n "$run" ] || continue
  parent="$(_bf_worktree_path "$rig" "$base" "$run/run")" || exit 1
  # Units are cleaned before their run, and a kept unit keeps its run. A run
  # with no checkout of its own (abort leaves the empty folder) has nothing to
  # clean or retain.
  owned=()
  for path in "$(dirname "$parent")"/units/* "$parent"; do
    [ -d "$path" ] || continue
    branch="bulletfarm/run-$run"
    if [ "$path" != "$parent" ]; then
      unit="${path##*/}"; _bf_worktree_id "$unit" >/dev/null 2>&1 || continue
      branch="bulletfarm/unit-$run/$unit"
    fi
    ! _bf_worktree_owned "$rig" "$path" "$branch" || owned+=("$path")
  done
  [ "${#owned[@]}" -gt 0 ] || continue
  state="$("${GC_BIN:-gc}" "${gc_args[@]}" show "$run" --json)" || exit 2
  state="$(jq -c --arg id "$run" 'if type=="array" then .[0] else . end |
    select(.id==$id and .issue_type=="convoy" and .status=="closed")' <<< "$state")" || exit 2
  [ -n "$state" ] || continue
  bf_worktree_change_merged "$state" "$run" || continue
  units_kept=""
  for path in "${owned[@]}"; do
    unit=""; branch="bulletfarm/run-$run"
    if [ "$path" != "$parent" ]; then
      unit="${path##*/}"; branch="bulletfarm/unit-$run/$unit"
    fi
    if [ "$action" = clean-stale ]; then
      args=("$rig" "$base" "$run")
      [ -z "$unit" ] || args+=("$unit")
      if bf_worktree_remove "${args[@]}"; then printf 'Removed %s\n' "$path"; else rc=1; fi
      continue
    fi
    # What cleanup would keep, and why, so the list does not offer it as removable.
    kept=""; status=0
    kept="$(bf_worktree_kept_reason "$rig" "$path" "$branch")" || status=$?
    [ "$status" -le 1 ] || exit 2
    [ "$status" = 1 ] || kept=""
    if [ -z "$unit" ] && [ -z "$kept" ] && [ -n "$units_kept" ]; then
      kept="its unit $units_kept is kept, so the run checkout stays too"
    fi
    if [ -n "$unit" ] && [ -n "$kept" ] && [ -z "$units_kept" ]; then units_kept="$unit"; fi
    if [ "$BF_JSON" = 1 ]; then
      jq -nc --arg r "$run" --arg u "$unit" --arg p "$path" --arg b "$branch" --arg k "$kept" \
        '{run_id:$r,unit_id:$u,path:$p,branch:$b} + (if $k == "" then {} else {kept_reason:$k} end)' >> "$out" || exit 2
    elif [ -n "$kept" ]; then
      printf '%s\t%s\tkept: %s\n' "$branch" "$path" "$kept"
    else
      printf '%s\t%s\n' "$branch" "$path"
    fi
  done
done <<< "$runs"
if [ "$BF_JSON" = 1 ]; then jq -s '{worktrees:.}' "$out" || exit 2; fi
exit "$rc"
