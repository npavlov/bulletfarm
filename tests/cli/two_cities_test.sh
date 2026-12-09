# Two cities on one host, each with its own control center: a verb given
# --city talks to that city's service, found through the address the service
# records in the city, and refuses another city's service before sending
# anything (bf-3qx.1.37). Both directories are named "city": each is named by
# its Gas City name (bf-3qx.1.45).
. "$(dirname "$0")/../helpers.sh"
t_scratch
t_build_control_center || exit 1
bf="$T_ROOT/bin/bulletfarm"
unset BULLETFARM_API_URL BULLETFARM_CITY_DIR GC_CITY_PATH GC_CITY BULLETFARM_RIG BULLETFARM_RIG_DIR
north="$T_SCRATCH/north/city" south="$T_SCRATCH/south/city" east="$T_SCRATCH/east/city"
for c in "$north" "$south" "$east"; do mkdir -p "$c/.gc"; touch "$c/city.toml"; done
printf 'workspace_name = "north"\n' > "$north/.gc/site.toml"
printf 'workspace_name = "south"\n' > "$south/.gc/site.toml"
export GC_BIN="$T_SCRATCH/gc"
cat > "$GC_BIN" <<'GC'
#!/bin/bash
case "$*" in
  *'version --json') printf '{"ok":true,"schema_version":"1","version":"1.5.1"}\n' ;;
  *'bd list --limit 1 --json') echo '[]' ;;
  *) exit 1 ;;
esac
GC
chmod +x "$GC_BIN"
# Nothing in this test may reach a control center on the default port.
port() { ruby --disable-gems -rsocket -e 'TCPServer.open("127.0.0.1", 0) { |s| puts s.addr[1] }'; }
export BF_API_DEFAULT_URL="http://127.0.0.1:$(port)"

pids=""
stop_all() { for p in $pids; do kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; done; pids=""; }
trap 'stop_all; t_cleanup' EXIT
serve() { # serve CITY → the service's pid in $served_pid once it recorded its address
  local p i; p="$(port)"
  "$BULLETFARM_CC_BIN" serve -city "$1" -rig demo -gc "$GC_BIN" -listen "127.0.0.1:$p" > "$1.log" 2>&1 &
  served_pid=$!; pids="$pids $served_pid"
  for ((i=0; i<100; i++)); do [ -s "$1/.gc/bulletfarm/control-center.json" ] && return 0; sleep 0.1; done
  cat "$1.log" >&2; return 1
}
serve "$north" || exit 1; north_pid=$served_pid
serve "$south" || exit 1
north_url="$(jq -r .url "$north/.gc/bulletfarm/control-center.json")"
t_contains 'the service records its loopback address in the city' 'http://127.0.0.1:' "$north_url"
t_eq 'the record names the city it serves' "$north" "$(jq -r .cityPath "$north/.gc/bulletfarm/control-center.json")"

t_status 'health of the north city' 0 "$bf" --city "$north" health
t_contains 'north health names north by its Gas City name' "City  north  $north" "$T_OUT"
t_status 'health of the south city' 0 "$bf" --city "$south" health
t_contains 'south health names south' "City  south  $south" "$T_OUT"
t_status 'south context over JSON' 0 "$bf" --city "$south" health --json
t_eq 'the south service serves south' "south $south" "$(jq -r '"\(.context.cityName) \(.context.cityPath)"' <<< "$T_OUT")"

t_status 'a write lands in the city given' 0 "$bf" --city "$south" budget set day 500
t_status 'south budget' 0 "$bf" --city "$south" budget show --json
t_eq 'south day limit set' 500 "$(jq -r '.[] | select(.scope == "day") | .limit' <<< "$T_OUT")"
t_status 'north budget' 0 "$bf" --city "$north" budget show --json
t_eq 'north day limit untouched' 0 "$(jq -r '.[] | select(.scope == "day") | .limit' <<< "$T_OUT")"
t_status 'the city around the current directory selects its service' 0 \
  /bin/bash -c 'cd "$1" && "$2" budget show --json' _ "$south" "$bf"
t_eq 'cwd city reads south' 500 "$(jq -r '.[] | select(.scope == "day") | .limit' <<< "$T_OUT")"
# The budget table uses the panel's Guzzoline words, never "witness" (bf-3qx.1.49).
t_status 'the Code Review budget by its product name' 0 "$bf" --city "$south" budget set review 70
t_status 'south budget table' 0 "$bf" --city "$south" budget show
t_contains 'day budget words' $'Today (UTC)\t0\t500\tWithin budget' "$T_OUT"
t_contains 'Code Review budget words' $'Code Review today (UTC)\t0\t70\tWithin budget' "$T_OUT"
t_contains 'run budget words' $'Each run\t0\tUnlimited\tUnlimited' "$T_OUT"
t_not_contains 'no legacy identifier in the table' 'witness' "$T_OUT"
t_status 'the legacy identifier is still accepted' 0 "$bf" --city "$south" budget set witness 71 --json
t_eq 'stored as the Code Review budget' 71 "$(jq -r '.[] | select(.scope == "witness") | .limit' <<< "$T_OUT")"

# An explicit address that serves another city is refused before the write.
t_status 'another city service is refused' 2 env BULLETFARM_API_URL="$north_url" "$bf" --city "$south" budget set day 7
t_contains 'refusal names both cities' "serves the city $north, not $south" "$T_OUT"
t_contains 'refusal says nothing was sent' 'nothing was sent' "$T_OUT"
t_status 'north still has no day limit' 0 "$bf" --city "$north" budget show --json
t_eq 'refused write did not land' 0 "$(jq -r '.[] | select(.scope == "day") | .limit' <<< "$T_OUT")"

# A city whose record points at another city's service (a reused port).
cp -f "$north/.gc/bulletfarm/control-center.json" "$east/.gc/bulletfarm-record.json"
mkdir -p "$east/.gc/bulletfarm"
mv -f "$east/.gc/bulletfarm-record.json" "$east/.gc/bulletfarm/control-center.json"
t_status 'a stale record reaching another city is refused' 2 "$bf" --city "$east" network local
t_contains 'stale record refusal' "serves the city $north, not $east" "$T_OUT"
rm -f "$east/.gc/bulletfarm/control-center.json"
# No record and nothing on the default address: no fallback to another city.
t_status 'a city without a control center' 2 "$bf" --city "$east" health
t_contains 'says no control center serves it' "no control center serves the city $east" "$T_OUT"
t_contains 'says how to start one' "bulletfarm-cc service install -city $east" "$T_OUT"
# The default address answering for another city is refused too.
t_status 'the default service of another city is refused' 2 env BF_API_DEFAULT_URL="$north_url" "$bf" --city "$east" devices
t_contains 'default refusal names the served city' "serves the city $north, not $east" "$T_OUT"

kill "$north_pid"; wait "$north_pid" 2>/dev/null
t_status 'the record goes with the service' 1 test -e "$north/.gc/bulletfarm/control-center.json"
t_done
