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
# Scratch cities live under /tmp (t_scratch), which setup refuses.
export BULLETFARM_ALLOW_TEMPORARY=1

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

# t_scratch — set T_SCRATCH to a fresh directory under /tmp, removed at exit;
# under tests/run.sh it is inside that run's own directory. Call it directly,
# not in $(...): the trap must be set in the test's shell.
t_scratch() {
  # Without a directory T_SCRATCH would become the current one, and be deleted.
  T_SCRATCH="$(mktemp -d "${BF_TEST_SCRATCH:-/tmp}/bf-test.XXXXXX")" || exit 1
  T_SCRATCH="$(cd "$T_SCRATCH" && pwd -P)"
  trap 't_cleanup' EXIT
}

# t_cleanup — stop the store servers of every city in the scratch directory,
# then remove it. A test with an EXIT trap of its own ends it with this. When a
# server cannot be stopped the directory stays and the test fails.
t_cleanup() {
  [ -n "$T_SCRATCH" ] || return 0
  trap '' HUP INT TERM   # a second Ctrl-C must not leave a server behind
  if ! t_stop_servers "$T_SCRATCH"; then
    printf '  not ok: store servers still run in %s, which was kept: pid %s\n' "$T_SCRATCH" "$(t_servers "$T_SCRATCH" | tr '\n' ' ')"
    exit 1
  fi
  rm -rf "$T_SCRATCH"
}

# t_servers DIR — the pids of the bd proxies and Dolt servers whose data
# directory is inside DIR, which need not exist any more. gc and bd detach them
# from the test, so the command line is what still ties them to it. Any DIR but
# a scratch directory has none: a city in use is never touched.
t_servers() {
  case "$1" in /tmp/bf[.-]?*|/private/tmp/bf[.-]?*) ;; *) return 0 ;; esac
  ps axwwo pid=,command= | awk -v dir="${1#/private}/" '
    function inside(path) { sub(/^\/private/, "", path); return index(path, dir) == 1 }
    { n = split($2, exe, "/"); server = exe[n] " " $3 }
    server == "dolt sql-server" || server == "bd db-proxy-child" {
      for (i = 4; i < NF; i++)
        if (($i == "--config" || $i == "--root") && inside($(i + 1))) { print $1; next }
    }'
}

# t_stop_servers DIR — stop them; false when one still runs after 10 seconds.
# Killed outright, as bd dolt stop does: their data is about to be deleted.
# Looks again until none is left, because any bd command starts them anew.
t_stop_servers() {
  local i pids
  for ((i=0; i<100; i++)); do
    pids="$(t_servers "$1")"
    [ -n "$pids" ] || return 0
    # shellcheck disable=SC2086 # one pid per word
    kill -KILL $pids 2>/dev/null
    sleep 0.1
  done
  return 1
}

# t_gc_gate CITY CMD... — run CMD as gc 1.5.3 runs a gate's exec check
# (conditionPATH and ConditionEnv.Environ in its internal/convergence/
# condition.go): PATH is the folders of bd, gc, dolt and jq, then the system's
# three, whatever the caller's PATH holds; HOME is the city.
t_gc_gate() {
  local city="$1" name dir path="" pass=()
  shift
  for name in bd gc dolt jq; do
    dir="$(type -P "$name")" || continue
    dir="${dir%/*}"
    case ":$path" in *":$dir:"*) ;; *) path="$path$dir:" ;; esac
  done
  for name in $(compgen -e); do
    case "$name" in GC_*|BEADS_*) pass+=("$name=${!name}") ;; esac
  done
  env -i PATH="$path/usr/local/bin:/usr/bin:/bin" HOME="$city" TMPDIR="${TMPDIR:-/tmp}" ${pass[@]+"${pass[@]}"} "$@" </dev/null
}

# t_claude_trusts CONFIG-DIR RIG... — make CONFIG-DIR the Claude Code
# configuration of this test, with RIGs as folders the operator trusts. Without
# it a check would read the trust of whoever runs the tests.
t_claude_trusts() {
  export CLAUDE_CONFIG_DIR="$1"; shift
  mkdir -p "$CLAUDE_CONFIG_DIR"
  jq -n '{projects: ([$ARGS.positional[] | {(.): {hasTrustDialogAccepted: true}}] | add)}' --args "$@" > "$CLAUDE_CONFIG_DIR/.claude.json"
}

t_done() {
  if [ "$T_FAILS" -eq 0 ]; then
    printf '  %d assertions passed\n' "$T_COUNT"
    exit 0
  fi
  printf '  %d of %d assertions failed\n' "$T_FAILS" "$T_COUNT"
  exit 1
}

# Build bulletfarm-cc into the scratch directory unless BULLETFARM_CC_BIN names
# one. Gates validate receipts with it, and a checkout may have none built.
t_build_control_center() {
  [ -z "${BULLETFARM_CC_BIN:-}" ] || return 0
  export BULLETFARM_CC_BIN="$T_SCRATCH/bulletfarm-cc"
  (cd "$T_ROOT/control-center" && go build -o "$BULLETFARM_CC_BIN" ./cmd/bulletfarm-cc)
}

# Start the service for a disposable city and publish its loopback URL to
# operator commands. The caller's EXIT trap should call t_stop_control_center.
t_start_control_center() {
  local city="$1" rig="$2" port i
  t_build_control_center || return 1
  port="$(ruby --disable-gems -rsocket -e 'TCPServer.open("127.0.0.1", 0) { |s| puts s.addr[1] }')" || return 1
  export BULLETFARM_API_URL="http://127.0.0.1:$port"
  "$BULLETFARM_CC_BIN" serve -city "$city" -rig "$rig" -gc "${GC_BIN:-gc}" -listen "127.0.0.1:$port" > "$T_SCRATCH/service.log" 2>&1 &
  T_CC_PID=$!
  for ((i=0; i<100; i++)); do
    if curl --silent --fail --max-time 1 "$BULLETFARM_API_URL/api/v1/network" >/dev/null; then return 0; fi
    kill -0 "$T_CC_PID" 2>/dev/null || break
    sleep 0.1
  done
  cat "$T_SCRATCH/service.log" >&2
  return 1
}

t_stop_control_center() {
  if [ -n "${T_CC_PID:-}" ]; then
    kill "$T_CC_PID" 2>/dev/null || true
    wait "$T_CC_PID" 2>/dev/null || true
    T_CC_PID=""
  fi
}

# t_stop_city CITY RIG... — stop the store servers of a live test's city that was
# never started; t_cleanup stops any this leaves. Not with gc stop: it starts the
# city's server to look up every session each agent could have, which takes
# minutes, and cut short it leaves that server running.
t_stop_city() {
  ( . "$T_ROOT/lib/beads.sh"; bf_store_servers_stop "$@" ) || true
}
