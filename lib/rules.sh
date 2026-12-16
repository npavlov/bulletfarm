#!/usr/bin/env bash
# Collect every harness's tracked instructions in the given worktree.
# Prints a JSON array in application order. See docs/rules-catalogue.md.
BF_RULES_COLLECTOR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/rules.rb"

# bf_rules_tree WORKTREE — the tree whose rules govern work in WORKTREE. A
# reviewed change (commands/review-sweep/checkout.sh) is governed by the branch
# it targets, checked out beside it: its own rule files are under review.
bf_rules_tree() {
  local tree
  tree="$(cd "$1" 2>/dev/null && pwd -P)" || { printf '%s\n' "$1"; return 0; }
  case "$tree/" in
    */.gc/bulletfarm/reviews/*/inputs/checkout/*)
      tree="${tree%%/inputs/checkout*}/inputs/target"
      [ -d "$tree" ] || { printf 'rules: the review has no checkout of its target branch\n' >&2; return 1; } ;;
  esac
  printf '%s\n' "$tree"
}

bf_rules_collect() {
  if [ "$#" -ne 1 ]; then
    printf 'usage: bf_rules_collect WORKTREE\n' >&2
    return 2
  fi
  local tree
  tree="$(bf_rules_tree "$1")" || return 1
  ruby --disable-gems "$BF_RULES_COLLECTOR" collect "$tree"
}

bf_rules_select() {
  if [ "$#" -lt 2 ]; then
    printf 'usage: bf_rules_select WORKTREE implement|review [PATH_OR_GLOB...]\n' >&2
    return 2
  fi
  local tree
  tree="$(bf_rules_tree "$1")" || return 1
  shift
  ruby --disable-gems "$BF_RULES_COLLECTOR" select "$tree" "$@"
}

bf_rules_prompt() {
  if [ "$#" -lt 2 ]; then
    printf 'usage: bf_rules_prompt WORKTREE implement|review [PATH_OR_GLOB...]\n' >&2
    return 2
  fi
  local tree
  tree="$(bf_rules_tree "$1")" || return 1
  shift
  ruby --disable-gems "$BF_RULES_COLLECTOR" prompt "$tree" "$@"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    --select) shift; bf_rules_select "$@" ;;
    --prompt) shift; bf_rules_prompt "$@" ;;
    *) bf_rules_collect "$@" ;;
  esac
fi
