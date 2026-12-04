#!/usr/bin/env bash
set -u
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/city-dir.sh"
. "$dir/../../lib/rig-dir.sh"
. "$dir/../../lib/worktree.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
if [ "$BF_HELP" = 1 ]; then cat "$dir/help.md"; exit 0; fi
if [ "$#" -ne 1 ]; then cat "$dir/help.md" >&2; exit 2; fi
action="$1"
case "$action" in list-stale) ;; clean-stale) [ "$BF_JSON" = 0 ] || { bf_err 'clean-stale does not support --json'; exit 2; } ;;
  *) cat "$dir/help.md" >&2; exit 2 ;; esac
city="$(bf_city_dir)" && bf_resolve_rig "$city" || exit 2
rig="$BF_RIG_DIR"; base="$BF_WORKTREE_BASE"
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
  [ -d "$(dirname "$parent")" ] || continue
  if [ "$action" = clean-stale ]; then
    state="$("${GC_BIN:-gc}" "${gc_args[@]}" show "$run" --json)" || exit 2
    printf '%s' "$state" | jq -e --arg id "$run" 'if type=="array" then .[0] else . end |
      .id==$id and .issue_type=="convoy" and .status=="closed"' >/dev/null || continue
  fi
  for path in "$(dirname "$parent")"/units/* "$parent"; do
    [ -d "$path" ] || continue
    unit=""; branch="bulletfarm/run-$run"
    if [ "$path" != "$parent" ]; then
      unit="${path##*/}"; _bf_worktree_id "$unit" >/dev/null 2>&1 || continue
      branch="bulletfarm/unit-$run/$unit"
    fi
    _bf_worktree_owned "$rig" "$path" "$branch" || continue
    if [ "$action" = clean-stale ]; then
      args=("$rig" "$base" "$run")
      [ -z "$unit" ] || args+=("$unit")
      if bf_worktree_remove "${args[@]}"; then printf 'Removed %s\n' "$path"; else rc=1; fi
    elif [ "$BF_JSON" = 1 ]; then
      jq -nc --arg r "$run" --arg u "$unit" --arg p "$path" --arg b "$branch" \
        '{run_id:$r,unit_id:$u,path:$p,branch:$b}' >> "$out" || exit 2
    else
      printf '%s\t%s\n' "$branch" "$path"
    fi
  done
done <<< "$runs"
if [ "$BF_JSON" = 1 ]; then jq -s '{worktrees:.}' "$out" || exit 2; fi
exit "$rc"
