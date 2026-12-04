# shellcheck shell=bash
# tests/helpers.sh — assertions shared by the contract tests. Source it.
#
# A test file is a plain bash script: it calls the assertions below and ends
# with `t_done`, which exits non-zero if any assertion failed.

set -u

T_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T_FAILS=0
T_COUNT=0
T_SCRATCH=""

t_fail() { T_FAILS=$((T_FAILS + 1)); printf '  not ok: %s\n' "$*"; }
t_ok() { :; }

# t_eq NAME EXPECTED ACTUAL
t_eq() {
  T_COUNT=$((T_COUNT + 1))
  if [ "$2" = "$3" ]; then t_ok; else t_fail "$1: expected [$2], got [$3]"; fi
}

# t_contains NAME NEEDLE HAYSTACK
t_contains() {
  T_COUNT=$((T_COUNT + 1))
  case "$3" in
    *"$2"*) t_ok ;;
    *) t_fail "$1: [$2] not found in: $3" ;;
  esac
}

# t_not_contains NAME NEEDLE HAYSTACK
t_not_contains() {
  T_COUNT=$((T_COUNT + 1))
  case "$3" in
    *"$2"*) t_fail "$1: [$2] unexpectedly found in: $3" ;;
    *) t_ok ;;
  esac
}

# t_status NAME EXPECTED-CODE COMMAND... — run COMMAND, compare its exit code.
# Its combined output is left in $T_OUT.
t_status() {
  local name="$1" want="$2" got
  shift 2
  T_COUNT=$((T_COUNT + 1))
  T_OUT="$("$@" 2>&1)"
  got=$?
  if [ "$got" = "$want" ]; then t_ok; else t_fail "$name: exit $got, want $want; output: $T_OUT"; fi
}

# t_scratch — set T_SCRATCH to a fresh directory under /tmp, removed at exit.
# Call it directly, not in $(...): the trap must be set in the test's shell.
t_scratch() {
  T_SCRATCH="$(mktemp -d /tmp/bf-test.XXXXXX)"
  T_SCRATCH="$(cd "$T_SCRATCH" && pwd -P)"
  trap 't_cleanup' EXIT
}
t_cleanup() { [ -n "$T_SCRATCH" ] && rm -rf "$T_SCRATCH"; }

t_done() {
  if [ "$T_FAILS" -eq 0 ]; then
    printf '  %d assertions passed\n' "$T_COUNT"
    exit 0
  fi
  printf '  %d of %d assertions failed\n' "$T_FAILS" "$T_COUNT"
  exit 1
}
