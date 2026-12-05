# Real CLI and loopback Control Center operations share one validated QA watch
# in a disposable city. MCP's SDK operation coverage is in internal/server.
. "$(dirname "$0")/../helpers.sh"
t_scratch
bf="$T_ROOT/bin/bulletfarm"
city="$T_SCRATCH/city"
mkdir -p "$city/.gc"
: > "$city/city.toml"
printf '%s\n' '[[rig]]' 'name = "demo"' 'path = "/example/rig"' > "$city/.gc/site.toml"
export GC_BIN="$T_SCRATCH/gc" BF_TEST_BF="$bf"
cat > "$GC_BIN" <<'GC'
#!/bin/bash
city=""
if [ "${1:-}" = "--city" ]; then city="$2"; shift 2; fi
case "${1:-}" in
  version)
    printf '%s\n' '{"ok":true,"schema_version":"1","version":"1.5.1"}'
    ;;
  bulletfarm)
    shift
    exec "$BF_TEST_BF" --city "$city" "$@"
    ;;
  *) exit 1 ;;
esac
GC
chmod +x "$GC_BIN"
trap 't_stop_control_center; t_cleanup' EXIT
t_start_control_center "$city" demo || exit 1
orders="$BULLETFARM_API_URL/api/v1/qa-orders"
get_orders() { curl --silent --show-error --fail "$orders"; }

t_status 'CLI creates a disabled QA watch' 0 \
  "$bf" --city "$city" qa-order create qa-demo --forge github --repository example-org/widgets
t_status 'HTTP reads the CLI-created watch' 0 get_orders
t_eq 'HTTP sees normalized disabled watch' 'qa-demo/false/github/github.com/example-org/widgets/5m' \
  "$(jq -r '.orders[0]|"\(.name)/\(.enabled)/\(.forge)/\(.host)/\(.repository)/\(.interval)"' <<< "$T_OUT")"

t_status 'HTTP edits the shared watch' 0 curl --silent --show-error --fail -X PUT \
  -H 'Content-Type: application/json' \
  --data '{"forge":"github","repository":"example-org/widgets","rig":"demo","description":"Parity watch","interval":"2m","timeout":"10m"}' \
  "$orders/qa-demo"
t_status 'CLI reads the HTTP edit' 0 "$bf" --city "$city" qa-order list --json
t_eq 'edit preserves disabled state and settings' 'false/demo/Parity watch/2m/10m' \
  "$(jq -r '.orders[0]|"\(.enabled)/\(.rig)/\(.description)/\(.interval)/\(.timeout)"' <<< "$T_OUT")"

t_status 'HTTP enables the watch' 0 curl --silent --show-error --fail -X PUT \
  -H 'Content-Type: application/json' --data '{"enabled":true}' "$orders/qa-demo/enabled"
t_eq 'CLI observes HTTP enable' 'true' \
  "$("$bf" --city "$city" qa-order list --json | jq -r '.orders[0].enabled')"
t_status 'CLI edits an enabled watch' 0 "$bf" --city "$city" qa-order edit qa-demo \
  --settings '{"forge":"github","repository":"example-org/widgets","rig":"demo","description":"CLI edit","interval":"3m"}'
t_status 'HTTP reads the CLI edit' 0 get_orders
t_eq 'CLI edit preserves enabled state' 'true/CLI edit/3m/null' \
  "$(jq -r '.orders[0]|"\(.enabled)/\(.description)/\(.interval)/\(.timeout)"' <<< "$T_OUT")"

t_status 'CLI disables the watch' 0 "$bf" --city "$city" qa-order disable qa-demo
t_eq 'HTTP observes CLI disable' 'false' "$(get_orders | jq -r '.orders[0].enabled')"
t_status 'CLI enables the watch again' 0 "$bf" --city "$city" qa-order enable qa-demo
t_eq 'HTTP observes CLI enable' 'true' "$(get_orders | jq -r '.orders[0].enabled')"
t_status 'HTTP disables the watch' 0 curl --silent --show-error --fail -X PUT \
  -H 'Content-Type: application/json' --data '{"enabled":false}' "$orders/qa-demo/enabled"
t_eq 'CLI observes HTTP disable' 'false' \
  "$("$bf" --city "$city" qa-order list --json | jq -r '.orders[0].enabled')"

t_status 'HTTP removes the shared watch' 0 curl --silent --show-error --fail -X DELETE "$orders/qa-demo"
t_eq 'CLI observes HTTP removal' '0' "$("$bf" --city "$city" qa-order list --json | jq '.orders|length')"
t_status 'HTTP creates another disabled watch' 0 curl --silent --show-error --fail -X POST \
  -H 'Content-Type: application/json' --data '{"forge":"gitlab","repository":"example-org/widgets"}' \
  "$orders/qa-api"
t_eq 'CLI observes HTTP creation' 'qa-api/false/gitlab/gitlab.com/example-org/widgets' \
  "$("$bf" --city "$city" qa-order list --json | jq -r '.orders[0]|"\(.name)/\(.enabled)/\(.forge)/\(.host)/\(.repository)"')"
t_status 'CLI removes the HTTP-created watch' 0 "$bf" --city "$city" qa-order remove qa-api
t_eq 'HTTP observes CLI removal' '0' "$(get_orders | jq '.orders|length')"
t_done
