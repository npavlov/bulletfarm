. "$(dirname "$0")/../helpers.sh"
t_scratch
bf="$T_ROOT/bin/bulletfarm"
city="$T_SCRATCH/city"
mkdir -p "$city"
touch "$city/city.toml"
export GC_BIN="$T_SCRATCH/gc"
export BF_TEST_ORDER_FIXTURE="$T_ROOT/control-center/internal/livestate/testdata/order_list.json"
export BF_TEST_CITY="$city"
cat > "$GC_BIN" <<'GC'
#!/bin/bash
case "$*" in
  *'version --json')
    if [ -f "$BF_TEST_CITY/old" ]; then version=1.0.0; else version=1.5.1; fi
    printf '{"ok":true,"schema_version":"1","version":"%s"}\n' "$version" ;;
  "--city $BF_TEST_CITY order list --json") cat "$BF_TEST_ORDER_FIXTURE" ;;
  *'bulletfarm rig list --json') printf '{"ok":true,"city_name":"north","city_path":"%s","rigs":[]}\n' "$BF_TEST_CITY" ;;
  *'bd list --limit 1 --json')
    if [ -f "$BF_TEST_CITY/down" ]; then echo 'gc: controller unreachable' >&2; exit 1; fi
    echo '[]' ;;
  *) exit 1 ;;
esac
GC
chmod +x "$GC_BIN"
trap 't_stop_control_center; t_cleanup' EXIT
t_start_control_center "$city" demo || exit 1
t_status 'read healthy service over HTTP' 0 "$bf" health --json
t_eq 'healthy dependencies and storage' true "$(jq -r '.status == "ok" and .gc.ok and .store.ok and .storage.status == "ok" and .storage.database.sizeBytes > 0 and .storage.database.growth.samples == 1 and (.storage.artifacts.groups | length) == 4' <<< "$T_OUT")"
t_eq 'attached city and served rig' 'north demo configured' "$(jq -r '"\(.context.cityName) \(.context.rig) \(.context.rigSelection)"' <<< "$T_OUT")"
t_status 'health text' 0 "$bf" health
t_contains 'city named in text' "City  north  $city" "$T_OUT"
t_contains 'served rig named in text' 'Rig  demo  named at start' "$T_OUT"
t_contains 'how to serve another rig' 'bulletfarm-cc service install' "$T_OUT"
t_contains 'Gas City version visible' 'Gas City  ok  1.5.1' "$T_OUT"
t_contains 'database size visible' 'Database  ' "$T_OUT"
t_contains 'first growth sample explained' 'Database growth  One hourly sample is recorded' "$T_OUT"
t_contains 'retention state visible' 'Hourly storage samples are retained for 30 days.' "$T_OUT"
t_contains 'city reads visible' 'Gas City reads  ok' "$T_OUT"
# gc answers its version, but every read of the city fails.
touch "$city/down"
t_status 'unreadable city is a negative result' 1 "$bf" health --json
t_eq 'gc answers, city reads fail' true "$(jq -r '.status == "degraded" and .gc.ok and (.city.ok | not)' <<< "$T_OUT")"
t_status 'unreadable city in text' 1 "$bf" health
t_contains 'names the failing reads' 'Gas City reads  degraded  Gas City could not be read' "$T_OUT"
rm -f "$city/down"
touch "$city/old"
t_status 'degraded service is a negative result' 1 "$bf" health --json
t_eq 'degraded dependency retained' true "$(jq -r '.status == "degraded" and (.gc.ok | not) and .store.ok' <<< "$T_OUT")"
t_status 'health rejects arguments' 2 "$bf" health extra
t_status 'list native orders in selected city' 0 "$bf" --city "$city" order scheduled --json
t_eq 'ordered rig appears in native listing' 'app/nightly-cleanup' "$(jq -r '.orders[1].scoped_name' <<< "$T_OUT")"
t_status 'native order schedule in text' 0 "$bf" --city "$city" order scheduled
t_contains 'preserve disabled cron schedule' $'app/nightly-cleanup\tfalse\tcron\t0 3 * * *' "$T_OUT"
t_status 'native order list rejects extra argument' 2 "$bf" --city "$city" order scheduled extra
t_done
