#!/usr/bin/env bash
# Collect every harness's tracked instructions in the given worktree.
# Prints a JSON array in application order. See docs/rules-catalogue.md.
BF_RULES_COLLECTOR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/rules.rb"

bf_rules_collect() {
  if [ "$#" -ne 1 ]; then
    printf 'usage: bf_rules_collect WORKTREE\n' >&2
    return 2
  fi
  ruby --disable-gems "$BF_RULES_COLLECTOR" "$1"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  bf_rules_collect "$@"
fi
