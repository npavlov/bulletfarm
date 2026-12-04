. "$(dirname "$0")/../helpers.sh"
t_scratch
export BULLETFARM_CC_BIN="$T_SCRATCH/cc"
mkdir -p "$T_SCRATCH/city/.gc" "$T_SCRATCH/rig"
touch "$T_SCRATCH/city/city.toml"
printf '[[rig]]\nname="demo"\npath="%s"\n' "$T_SCRATCH/rig" > "$T_SCRATCH/city/.gc/site.toml"
cat > "$BULLETFARM_CC_BIN" <<'FAKE'
#!/bin/bash
printf '%s\n' '{"run":{"id":"demo-run","title":"Inspect","status":"open"},"units":[],"flow":"full","mode":"automatic"}'
FAKE
chmod +x "$BULLETFARM_CC_BIN"
t_status 'show prints recorded dispatch settings' 0 "$T_ROOT/bin/bulletfarm" --city "$T_SCRATCH/city" --rig demo show demo-run
t_contains 'full flow' 'Flow: full' "$T_OUT"
t_contains 'automatic approval' 'Dispatch mode: automatic' "$T_OUT"
t_done
