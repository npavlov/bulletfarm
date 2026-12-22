# Contract: tests/run.sh leaves no server of a scratch city's bead store behind,
# however a test ends, and touches no other. The servers are stand-ins: what
# finds them is the command line, as with the real bd proxy and Dolt server.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"; copy="$S/repo"
mkdir -p "$copy/tests/pack" "$S/bin" "$S/other"
cp -f "$T_ROOT/tests/run.sh" "$T_ROOT/tests/helpers.sh" "$copy/tests/"
git -C "$copy" init -q

# "dolt sql-server --config FILE" is bash under that name running the script
# "sql-server". Like the real one it does not end with its directory.
ln -s /bin/bash "$S/bin/dolt"; ln -s /bin/bash "$S/bin/bd"
for script in sql-server db-proxy-child; do printf 'for ((n=0;n<600;n++)); do sleep 0.2; done\n' > "$S/bin/$script"; done
cat > "$S/servers" <<STUB
# start_servers DIR — the two servers of the store in DIR, detached.
start_servers() {
  mkdir -p "\$1/.beads/dolt"
  (cd "$S/bin" && set -m && {
    ./bd db-proxy-child --root "\$1/.beads/dolt" --port 0 > /dev/null 2>&1 &
    ./dolt sql-server --config "\$1/.beads/dolt/config.yaml" > /dev/null 2>&1 &
  })
  printf '%s\n' "\$1" > "$S/started"
}
STUB
. "$S/servers"
started() { cat "$S/started" 2>/dev/null; }
count() { t_servers "$1" | wc -l | tr -d ' '; }
run() { env -u BF_TEST_JOBS "$BASH" "$copy/tests/run.sh" "$@"; }
# fixture BODY — the one test of the copy: a city's servers run, then BODY.
fixture() {
  rm -f "$S/started" "$S/ready"
  printf '. "$(dirname "$0")/../helpers.sh"\n. "%s"\nt_scratch\nstart_servers "$T_SCRATCH/city"\n%s\n' "$S/servers" "$1" > "$copy/tests/pack/city_test.sh"
  git -C "$copy" add -A
}
gone() {
  t_eq "$1: no server is left" 0 "$(count "$(started)")"
  t_eq "$1: its directory is deleted" no "$([ -e "$(dirname "$(started)")" ] && echo yes || echo no)"
}

# Another city's servers, outside what the runner created.
start_servers "$S/other/city"
t_eq 'the stand-ins look like servers' 2 "$(count "$S/other")"
t_eq 'a directory whose name only starts the same is another one' 0 "$(count "$S/oth")"

fixture 't_done'
t_status 'a test that ends with servers running' 0 run
gone 'passed'
fixture 't_fail "a wrong value"; t_done'
t_status 'a failed test' 1 run
gone 'failed'
# What gc stop does when it is cut short, by its time limit or by a signal.
fixture "trap '(kill -TERM \$BASHPID 2>/dev/null; exit 1) || true; t_cleanup' EXIT; exit 1"
t_status 'a stop that fails' 1 run
gone 'stop failed'

for jobs in 1 2; do
  fixture "trap 'rm -rf \"\$T_SCRATCH\"' EXIT; t_done"
  t_status "-j $jobs: a test that deletes its directory first fails" 1 run -j "$jobs"
  t_contains "-j $jobs: and says why" 'left the server of a bead store running' "$T_OUT"
  gone "-j $jobs, deleted"
  fixture 'kill -KILL $$'
  t_status "-j $jobs: a killed test fails" 1 run -j "$jobs"
  gone "-j $jobs, killed"

  for signal in INT TERM; do
    fixture ": > \"$S/ready\"; out=\"\$(sleep 60)\"; echo went-on; t_done"
    # Job control, or the runner would start with Ctrl-C ignored. It stays
    # ignored when this test itself runs in the background, so Ruby resets it.
    set -m; env -u BF_TEST_JOBS ruby --disable-gems -e 'trap("INT", "DEFAULT"); exec(*ARGV)' "$BASH" "$copy/tests/run.sh" -j "$jobs" > "$S/out" 2>&1 & pid=$!; set +m
    for ((n=0;n<100;n++)); do [ ! -e "$S/ready" ] || break; sleep 0.1; done
    t_eq "-j $jobs: the servers run before the $signal" 2 "$(count "$(started)")"
    kill "-$signal" "$pid"
    wait "$pid" 2>/dev/null; code=$?
    t_eq "-j $jobs: $signal ends the run" "$([ "$signal" = INT ] && echo 130 || echo 143)" "$code"
    t_not_contains "-j $jobs: and the test" went-on "$(cat "$S/out")"
    gone "-j $jobs, $signal"
  done
done
t_eq "another city's servers still run" 2 "$(count "$S/other")"
t_eq 'the runs left nothing in the scratch directory' '' "$(find "$S" -mindepth 1 -maxdepth 1 -name 'bf*')"
t_done
