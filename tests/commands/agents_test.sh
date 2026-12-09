. "$(dirname "$0")/../helpers.sh"
t_scratch
bf="$T_ROOT/bin/bulletfarm"
export BULLETFARM_CITY_DIR="$T_SCRATCH/city" BULLETFARM_RIG=demo
mkdir -p "$BULLETFARM_CITY_DIR" "$T_SCRATCH/bin"
touch "$BULLETFARM_CITY_DIR/city.toml"
if [ -z "${BULLETFARM_CC_BIN:-}" ]; then
  export BULLETFARM_CC_BIN="$T_SCRATCH/bulletfarm-cc"
  (cd "$T_ROOT/control-center" && go build -o "$BULLETFARM_CC_BIN" ./cmd/bulletfarm-cc) || exit 1
fi
export GC_BIN="$T_SCRATCH/bin/gc" BF_TEST_DIR="$T_SCRATCH"
cat > "$GC_BIN" <<'FAKE'
#!/bin/bash
[ "$1" = --city ] && [ "$2" = "$BULLETFARM_CITY_DIR" ] || exit 1
shift 2
case "$*" in
  'bd show demo-1 --json') echo '[{"id":"demo-1","issue_type":"session","status":"open","metadata":{"template":"demo/bulletfarm.backend","state":"active"}}]' ;;
  'bd show demo-2 --json') echo '[{"id":"demo-2","issue_type":"session","status":"open","metadata":{"template":"demo/bulletfarm.tester","state":"suspended"}}]' ;;
  'bd show other-1 --json') echo '[{"id":"other-1","issue_type":"session","status":"open","metadata":{"template":"other/bulletfarm.backend","state":"active"}}]' ;;
  '--rig demo session list --state all --json'|'--rig demo session list --state active --json'|'--rig demo session list --state active --template demo/bulletfarm.backend --json'|'--rig demo session list --state suspended --template demo/bulletfarm.tester --json')
    echo '{"ok":true,"sessions":[{"id":"demo-1","template":"demo/bulletfarm.backend","session_name":"native-worker-1","state":"active"},{"id":"demo-2","template":"demo/bulletfarm.tester","session_name":"dormant","state":"suspended"},{"id":"other-1","template":"other/bulletfarm.backend","session_name":"foreign","state":"active"}]}' ;;
  '--rig demo session suspend demo-1 --json')
    echo "$*" >> "$BF_TEST_DIR/suspend"
    echo '{"ok":true,"action":"suspend","session_id":"demo-1","state":"suspended"}' ;;
  'bd list --all --include-ephemeral --limit 0 --type session --id demo-1,demo-2 --json')
    echo '[{"id":"demo-1","metadata":{"provider":"claude","command":"claude --model fixture-large --effort high --effort low"}}]' ;;
  *'bd list '*) echo '[]' ;;
  'config show --json') echo '{"config":{"Session":{"Socket":"demo-socket"},"Workspace":{"Name":"another"}}}' ;;
  *) exit 1 ;;
esac
FAKE
cat > "$T_SCRATCH/bin/tmux" <<'FAKE'
#!/bin/bash
[ "$1" = -L ] && [ "$2" = demo-socket ] || exit 1
shift 2
case "$*" in
  'display-message -p -t =native-worker-1: #{session_id}') echo '$5' ;;
  'show-environment -t $5 GC_SESSION_ID') echo "GC_SESSION_ID=${BF_TEST_RUNTIME_ID:-demo-1}" ;;
  'show-environment -t $5 GC_CITY_PATH') echo "GC_CITY_PATH=${BF_TEST_RUNTIME_CITY:-$BULLETFARM_CITY_DIR}" ;;
  'attach-session -E -r -t $5')
    [ -z "${TMUX:-}" ] && [ -z "${TMUX_PANE:-}" ] || exit 1
    echo "$*" >> "$BF_TEST_DIR/attach" ;;
  *) exit 1 ;;
esac
FAKE
chmod +x "$GC_BIN" "$T_SCRATCH/bin/tmux"
export PATH="$T_SCRATCH/bin:$PATH"
t_status 'ls shows only selected rig sessions' 0 "$bf" agents list --json
t_eq 'foreign session excluded' '["demo-1","demo-2"]' "$(jq -c '[.agents[].id]' <<< "$T_OUT")"
t_eq 'configured model from the launch command' 'fixture-large configured low configured' "$(jq -r '.agents[0] | "\(.model) \(.modelSource) \(.effort) \(.effortSource)"' <<< "$T_OUT")"
t_status 'list table' 0 "$bf" agents list
t_contains 'model and effort columns' "demo-1	backend	active	fixture-large (configured)	low (configured)" "$T_OUT"
t_contains 'unknown when gc recorded no launch command' "demo-2	tester	suspended	Unknown	Unknown" "$T_OUT"
t_status 'state-filtered list through pack entry' 0 "$bf" agents list --state active --json
t_eq 'only active returned' '["demo-1"]' "$(jq -c '[.agents[].id]' <<< "$T_OUT")"
t_status 'unknown state fails at usage boundary' 2 "$bf" agents list --state missing
t_status 'show resolves exact durable ID' 0 "$bf" agents show demo-1 --json
t_eq 'native session name from Gas City' native-worker-1 "$(jq -r .sessionName <<< "$T_OUT")"
t_status 'only the selected session is suspended' 0 "$bf" agents stop demo-1 --json
t_eq 'suspension acknowledged' suspended "$(jq -r .state <<< "$T_OUT")"
t_status 'foreign session cannot be stopped' 1 "$bf" agents stop other-1
t_eq 'one call to fake suspend' 1 "$(wc -l < "$T_SCRATCH/suspend" | tr -d ' ')"
TMUX=inside TMUX_PANE='%9' t_status 'readonly client uses immutable tmux target' 0 "$bf" agents attach demo-1
t_status 'suspended session stays suspended' 1 "$bf" agents attach demo-2
t_status 'foreign session cannot be attached' 1 "$bf" agents attach other-1
BF_TEST_RUNTIME_ID=demo-3 t_status 'reused session name rejected' 1 "$bf" agents attach demo-1
BF_TEST_RUNTIME_CITY="$T_SCRATCH" t_status 'foreign city with same durable ID rejected' 1 "$bf" agents attach demo-1
t_status 'terminals do not return JSON' 2 "$bf" agents attach demo-1 --json
t_status 'option as a target rejected' 2 "$bf" agents attach --all
# A delayed host launch must look the agent up again; use a fake Terminal app.
cat > "$T_SCRATCH/bin/uname" <<'FAKE'
#!/bin/sh
echo Darwin
FAKE
cat > "$T_SCRATCH/bin/open" <<'FAKE'
#!/bin/sh
[ "$1" = -a ] && [ "$2" = Terminal ] && [ -x "$3" ] || exit 1
printf '%s' "$3" > "$BF_TEST_DIR/launcher"
FAKE
chmod +x "$T_SCRATCH/bin/uname" "$T_SCRATCH/bin/open"
t_status 'local panel requests a host terminal' 0 "$bf" agents --desktop attach demo-1
BF_TEST_RUNTIME_ID=demo-3 t_status 'deferred launcher rejects reassigned session' 1 /bin/bash "$(cat "$T_SCRATCH/launcher")"
t_eq 'only one readonly fake attach' 1 "$(wc -l < "$T_SCRATCH/attach" | tr -d ' ')"
t_done
