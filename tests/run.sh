#!/usr/bin/env bash
# tests/run.sh — run every contract test: tests/<area>/<name>_test.sh.
#
#   tests/run.sh              all tests
#   tests/run.sh lib          one area
#   tests/run.sh tests/lib/tiers_test.sh   one file
#   tests/run.sh -j 4 ...     four files at a time (or BF_TEST_JOBS=4)
#
# With -j a file's output appears when it ends, and the pipeline tests start
# first: they take minutes each, and every live one runs a city with its own
# stores, so leave the machine memory for as many as you ask for.
#
# Each test runs under macOS system bash (/bin/bash, 3.2) when it exists, so a
# bash 4+ construct fails here rather than on an operator's machine. Override
# with BF_TEST_BASH. Exit 0 when every test passes, 1 otherwise.
#
# The scratch directories of a run are inside one directory of its own. However
# the run ends (a failure, Ctrl-C), the bead store servers of every city in it are
# stopped before it is deleted, and a test that leaves one running fails.

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/helpers.sh
. "$ROOT/tests/helpers.sh"   # t_servers, t_stop_servers
if [ -n "${BF_TEST_BASH:-}" ]; then
  TEST_BASH="$BF_TEST_BASH"
elif [ -x /bin/bash ]; then
  TEST_BASH=/bin/bash
else
  TEST_BASH=bash
fi

jobs="${BF_TEST_JOBS:-1}"
if [ "${1:-}" = -j ]; then jobs="${2:-}"; shift; [ $# -eq 0 ] || shift; fi
case "$jobs" in ''|*[!0-9]*|0*) printf 'run.sh: -j needs a number of files to run at a time\n' >&2; exit 2 ;; esac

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

# A short path: a city keeps Unix sockets below it, whose paths are limited.
run="$(mktemp -d "${BF_TEST_SCRATCH:-/tmp}/bf.XXXXXX")" && run="$(cd "$run" && pwd -P)" || exit 1
export BF_TEST_SCRATCH="$run"
group=""

# in_group COMMAND... — run it in a process group of its own, so that an
# interrupt reaches every process of the tests, and this script outlives them.
in_group() {
  local rc
  set -m; "$@" & group=$!; set +m
  wait "$group"; rc=$?
  group=""
  return "$rc"
}

# interrupted CODE — end the tests, giving them a minute for their own cleanup.
interrupted() {
  local i
  trap '' HUP INT TERM
  if [ -n "$group" ]; then
    printf '\nrun.sh: interrupted, stopping the tests\n' >&2
    kill -TERM -- "-$group" 2>/dev/null
    for ((i=0; i<300; i++)); do kill -0 -- "-$group" 2>/dev/null || break; sleep 0.2; done
    kill -KILL -- "-$group" 2>/dev/null
  fi
  exit "$1"
}

finish() {
  local rc=$?
  trap '' HUP INT TERM
  if ! t_stop_servers "$run"; then
    printf 'run.sh: store servers still run in %s, which was kept: pid %s\n' "$run" "$(t_servers "$run" | tr '\n' ' ')" >&2
    [ "$rc" -ne 0 ] || rc=1
  else
    rm -rf "$run"
  fi
  exit "$rc"
}
trap finish EXIT
trap 'interrupted 129' HUP
trap 'interrupted 130' INT
trap 'interrupted 143' TERM

# Several at a time: each file's output and result go to a directory of their
# own. What changed the repository cannot be told apart here, so the whole run
# is compared and -j 1 finds the file.
if [ "$jobs" -gt 1 ]; then
  out="$run/out"; mkdir "$out" || exit 1
  before="$(repo_state)"
  { printf '%s\n' "$files" | grep '/pipeline/'; printf '%s\n' "$files" | grep -v '/pipeline/'; } | sed '/^$/d' | tr '\n' '\0' > "$run/files"
  # shellcheck disable=SC2016 # expanded by the shell xargs starts
  in_group xargs -0 -P "$jobs" -n 1 /bin/sh -c '
      out="$1" root="$2" bash="$3" rel="${4#"$2"/}"
      log="$out/$(printf %s "$rel" | tr / _)"
      if "$bash" "$4" > "$log" 2>&1 < /dev/null; then result=pass; else result=fail; fi
      printf "%s\n" "$rel" > "$log.$result"
      { printf "%s\n" "$rel"; cat "$log"; } > "$log.shown"; cat "$log.shown"
    ' run-one "$out" "$ROOT" "$TEST_BASH" < "$run/files"
  pass="$(find "$out" -name '*.pass' | wc -l | tr -d ' ')"
  failed="$(find "$out" -name '*.fail' -exec cat {} + | sort | sed 's/^/ /' | tr -d '\n')"
  fail="$(find "$out" -name '*.fail' | wc -l | tr -d ' ')"
  # A file without a result never ran to its end.
  asked="$(printf '%s\n' "$files" | sed '/^$/d' | wc -l | tr -d ' ')"
  if [ $((pass + fail)) -ne "$asked" ]; then
    printf '  not ok: %s of %s test files left no result\n' "$((asked - pass - fail))" "$asked"
    fail=$((asked - pass))
  fi
  if [ "$(repo_state)" != "$before" ]; then
    printf '  not ok: a test changed the repository (git -C %s status); run again with -j 1 to see which one\n' "$ROOT"
    fail=$((fail + 1)) failed="$failed (repository changed)"
  fi
  if [ -n "$(t_servers "$run")" ]; then
    printf '  not ok: a test left the server of a bead store running; stopping it. Run again with -j 1 to see which one\n'
    fail=$((fail + 1)) failed="$failed (server left running)"
  fi
  files=""
fi

for f in $files; do
  [ -n "$f" ] || continue
  rel="${f#"$ROOT"/}"
  printf '%s\n' "$rel"
  before="$(repo_state)"
  if in_group "$TEST_BASH" "$f" < /dev/null; then
    ok=1
  else
    ok=0
  fi
  if [ "$(repo_state)" != "$before" ]; then
    printf '  not ok: %s changed the repository (git -C %s status); tests must write only to scratch directories\n' "$rel" "$ROOT"
    ok=0
  fi
  if [ -n "$(t_servers "$run")" ]; then
    printf '  not ok: %s left the server of a bead store running; stopping it\n' "$rel"
    t_stop_servers "$run"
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
