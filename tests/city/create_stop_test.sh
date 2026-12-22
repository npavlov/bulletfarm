# Contract: a setup that fails or is interrupted leaves no server of the new
# city's store running, and never asks gc stop, which would start one. gc, bd and
# dolt are fakes; the servers are stand-ins that only look like the real ones.
. "$(dirname "$0")/../helpers.sh"
t_scratch
S="$T_SCRATCH"
mkdir -p "$S/bin" "$S/servers" "$S/rig" "$S/other/.beads"
git -C "$S/rig" init -q
# As in tests/pack/run_servers_test.sh: bash under the server's name, running a
# script named after its subcommand.
ln -s /bin/bash "$S/servers/dolt"; ln -s /bin/bash "$S/servers/bd"
for script in sql-server db-proxy-child; do printf 'for ((n=0;n<600;n++)); do sleep 0.2; done\n' > "$S/servers/$script"; done
cat > "$S/start" <<FAKE
#!/bin/bash
mkdir -p "\$1/.beads/dolt"
cd "$S/servers" && set -m
./bd db-proxy-child --root "\$1/.beads/dolt" --port 0 > /dev/null 2>&1 &
./dolt sql-server --config "\$1/.beads/dolt/config.yaml" > /dev/null 2>&1 &
FAKE
# gc init starts the store's servers, then fails or waits to be interrupted.
cat > "$S/bin/gc" <<FAKE
#!/bin/bash
printf '%s\n' "\$*" >> "$S/gc.log"
[ "\$1" = init ] || exit 1
for city; do :; done
"$S/start" "\$city"
: > "$S/ready"
[ ! -e "$S/wait" ] || sleep 60
exit 1
FAKE
# bd cannot open a store that was not finished.
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s/bd.log"\nexit 1\n' "$S" > "$S/bin/bd"
printf '#!/bin/bash\necho Example\n' > "$S/bin/dolt"
chmod +x "$S/start" "$S/bin/gc" "$S/bin/bd" "$S/bin/dolt"
create() { env PATH="$S/bin:$PATH" "$BASH" "$T_ROOT/city/create.sh" --city "$1" --rig-name widget --rig-path "$S/rig"; }
count() { t_servers "$1" | wc -l | tr -d ' '; }

"$S/start" "$S/other"
t_eq "another city's servers run" 2 "$(count "$S/other")"

t_status 'gc init fails' 1 create "$S/my cities/shop"
t_contains 'the operator can run it again' 'stopped half-way' "$T_OUT"
t_contains 'bd was asked first' 'dolt stop' "$(cat "$S/bd.log" 2>/dev/null)"
. "$T_ROOT/lib/beads.sh"
t_eq 'no server is left' '' "$(bf_store_servers "$S/my cities/shop")"
t_eq 'the servers had started' yes "$([ -e "$S/ready" ] && echo yes)"

for signal in INT TERM; do
  rm -f "$S/ready"; touch "$S/wait"
  # A group of its own, as a terminal gives it; Ruby resets an ignored Ctrl-C.
  set -m
  env PATH="$S/bin:$PATH" ruby --disable-gems -e 'trap("INT", "DEFAULT"); exec(*ARGV)' \
    "$BASH" "$T_ROOT/city/create.sh" --city "$S/city-$signal" --rig-name widget --rig-path "$S/rig" > "$S/out" 2>&1 & pid=$!
  set +m
  for ((n=0;n<100;n++)); do [ ! -e "$S/ready" ] || break; sleep 0.1; done
  t_eq "the servers run before the $signal" 2 "$(count "$S/city-$signal")"
  kill "-$signal" -- "-$pid"
  wait "$pid" 2>/dev/null
  t_eq "$signal leaves none" 0 "$(count "$S/city-$signal")"
done
rm -f "$S/wait"

t_not_contains 'gc stop is never asked' stop "$(cat "$S/gc.log")"
t_eq "another city's servers still run" 2 "$(count "$S/other")"
t_done
