#!/usr/bin/env bash
# Collect every harness's tracked instructions in the given worktree.
# Prints a JSON array in application order. See docs/rules-catalogue.md.
BF_RULES_COLLECTOR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/rules.rb"

bf_rules_collect() {
  if [ "$#" -ne 1 ]; then
    printf 'usage: bf_rules_collect WORKTREE\n' >&2
    return 2
  fi
  ruby --disable-gems "$BF_RULES_COLLECTOR" collect "$1"
}

bf_rules_select() {
  if [ "$#" -lt 2 ]; then
    printf 'usage: bf_rules_select WORKTREE implement|review [PATH_OR_GLOB...]\n' >&2
    return 2
  fi
  ruby --disable-gems "$BF_RULES_COLLECTOR" select "$@"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  if [ "${1:-}" = --select ]; then
    shift
    bf_rules_select "$@"
  else
    bf_rules_collect "$@"
  fi
fi
