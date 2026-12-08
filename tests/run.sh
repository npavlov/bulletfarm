#!/usr/bin/env bash
# tests/run.sh — run every contract test: tests/<area>/<name>_test.sh.
#
#   tests/run.sh              all tests
#   tests/run.sh lib          one area
#   tests/run.sh tests/lib/tiers_test.sh   one file
#
# Each test runs under macOS system bash (/bin/bash, 3.2) when it exists, so a
# bash 4+ construct fails here rather than on an operator's machine. Override
# with BF_TEST_BASH. Exit 0 when every test passes, 1 otherwise.

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ -n "${BF_TEST_BASH:-}" ]; then
  TEST_BASH="$BF_TEST_BASH"
elif [ -x /bin/bash ]; then
  TEST_BASH=/bin/bash
else
  TEST_BASH=bash
fi

files=""
if [ $# -eq 0 ]; then
  files="$(find "$ROOT/tests" -mindepth 2 -name '*_test.sh' | sort)"
else
  for arg in "$@"; do
    if [ -f "$arg" ]; then
      files="$files
$arg"
    elif [ -d "$ROOT/tests/$arg" ]; then
      files="$files
$(find "$ROOT/tests/$arg" -name '*_test.sh' | sort)"
    else
      printf 'run.sh: no such test or area: %s\n' "$arg" >&2
      exit 2
    fi
  done
fi

# Tests write only to scratch directories. A test that changes this repository
# (a commit, a tracked file, the index, or a new untracked file) fails, even if its own
# assertions passed: a scratch city once bound this checkout as its rig, and gc
# rewrote the tracked .beads/config.yaml. Outside a git work tree: no check.
repo_state() {
  git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
  { git -C "$ROOT" rev-parse HEAD
    git -C "$ROOT" status --porcelain=v1 --untracked-files=all
    git -C "$ROOT" diff HEAD --binary
    git -C "$ROOT" diff --cached --binary
  } 2>&1 | cksum
}

pass=0 fail=0 failed=""
for f in $files; do
  [ -n "$f" ] || continue
  rel="${f#"$ROOT"/}"
  printf '%s\n' "$rel"
  before="$(repo_state)"
  if "$TEST_BASH" "$f"; then
    ok=1
  else
    ok=0
  fi
  if [ "$(repo_state)" != "$before" ]; then
    printf '  not ok: %s changed the repository (git -C %s status); tests must write only to scratch directories\n' "$rel" "$ROOT"
    ok=0
  fi
  if [ "$ok" -eq 1 ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    failed="$failed $rel"
  fi
done

printf '\n%d test files passed, %d failed (bash: %s)\n' "$pass" "$fail" "$("$TEST_BASH" -c 'echo $BASH_VERSION')"
if [ "$fail" -ne 0 ]; then
  printf 'failed:%s\n' "$failed"
  exit 1
fi
exit 0
