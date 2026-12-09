# A stopped city or suspended rig advances nothing. Health, the automation
# lists and the last readiness run say so on the CLI as in the panel. A fake
# curl answers as the control center does.
. "$(dirname "$0")/../helpers.sh"
t_scratch
mkdir -p "$T_SCRATCH/bin" "$T_SCRATCH/city"
touch "$T_SCRATCH/city/city.toml"
export BULLETFARM_CITY_DIR="$T_SCRATCH/city" BF_TEST_DIR="$T_SCRATCH"
cat > "$T_SCRATCH/bin/curl" <<'FAKE'
#!/bin/bash
output=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --output) output="$2"; shift 2 ;;
    --) shift; break ;;
    *) shift ;;
  esac
done
halted='{"haltedBy":"rig_suspended","message":"Rig demo is suspended: no agent starts on its work and its automations'"'"' runs do not advance.","resume":"gc --city /home/dev/cities/north rig resume demo"}'
case "${1:-}" in
  */api/v1/health)
    printf '%s' '{"status":"degraded","version":"1.2.3","gc":{"ok":true,"version":"1.5.1"},"city":{"ok":true,"detail":"The rig'"'"'s bead store answered a read."},"store":{"ok":true},
      "halted":'"$halted"',"readiness":{"ready":false,"checkedAt":"2026-12-01T10:00:00Z","summary":"Doctor: 1 check failed; Preflight: 2 checks failed."},
      "storage":{"status":"ok","checkedAt":"2026-12-01T10:00:00Z","database":{"status":"ok","sizeBytes":4096,"mainBytes":4096,"walBytes":0,"schemaVersion":5,"objectsStatus":"ok","objects":[],"growth":{"available":false,"detail":"One hourly sample is recorded."}},
      "artifacts":{"status":"ok","groups":[]},"maintenance":{"historyRetention":"kept","sampleRetention":"30 days","logRotation":"none","backupCount":0,"backupsBytes":0}}}' > "$output" ;;
  */api/v1/context)
    # The CLI checks that this control center serves the city it selected.
    printf '{"cityName":"north","cityPath":"%s","rig":"demo","rigSelection":"configured","changeRig":"Restart with -rig NAME."}' "$BULLETFARM_CITY_DIR" > "$output" ;;
  */api/v1/review-orders)
    printf '%s' '{"orders":[{"name":"review-widgets","enabled":true,"forge":"github","host":"github.com","repository":"example/widgets"}],"halted":'"$halted"'}' > "$output" ;;
  *) printf '%s' '{"error":"not_found","message":"No such route."}' > "$output"; printf 404; exit 0 ;;
esac
printf 200
FAKE
chmod +x "$T_SCRATCH/bin/curl"
export PATH="$T_SCRATCH/bin:$PATH"
bf="$T_ROOT/bin/bulletfarm"

t_status 'a halted rig is a degraded health result' 1 "$bf" health
t_contains 'says what is halted and how to resume it' 'Gas City halted  Rig demo is suspended: no agent starts on its work' "$T_OUT"
t_contains 'names the resume command' 'Resume: gc --city /home/dev/cities/north rig resume demo' "$T_OUT"
t_contains 'reflects the last readiness run' 'Readiness  not ready  checked 2026-12-01T10:00:00Z  Doctor: 1 check failed; Preflight: 2 checks failed.' "$T_OUT"
t_contains 'storage still reported' 'Database  4096 bytes total' "$T_OUT"

t_status 'order list --activity names a halted rig' 0 "$bf" order list --activity
t_contains 'the enabled automation is listed' 'review-widgets' "$T_OUT"
t_contains 'says enabled automations do not run' 'Not running: Rig demo is suspended' "$T_OUT"
t_contains 'and how to resume them' 'run again after: gc --city /home/dev/cities/north rig resume demo' "$T_OUT"
t_done
