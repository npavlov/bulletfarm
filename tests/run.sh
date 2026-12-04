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

pass=0 fail=0 failed=""
for f in $files; do
  [ -n "$f" ] || continue
  rel="${f#"$ROOT"/}"
  printf '%s\n' "$rel"
  if "$TEST_BASH" "$f"; then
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
