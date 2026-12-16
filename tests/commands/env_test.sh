. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/worktree.sh"
t_scratch
export BULLETFARM_RIG=demo BULLETFARM_RIG_DIR="$T_SCRATCH/rig" BULLETFARM_WORKTREE_BASE="$T_SCRATCH/trees"
export BULLETFARM_CITY_DIR="$T_SCRATCH/city" GC_BIN="$T_SCRATCH/gc"
mkdir -p "$BULLETFARM_CITY_DIR/.gc/bulletfarm/profiles/demo"
touch "$BULLETFARM_CITY_DIR/city.toml"
git init -q --bare --initial-branch=main "$T_SCRATCH/remote.git"
git clone -q "$T_SCRATCH/remote.git" "$BULLETFARM_RIG_DIR"
mkdir -p "$BULLETFARM_RIG_DIR/.bulletfarm"
p="$BULLETFARM_RIG_DIR/.bulletfarm/profile.toml"
cat > "$p" <<'PROFILE'
schema = 1
languages = []
[surfaces]
all = ["**"]
[commands]
start = "exec ruby --disable-gems serve.rb"
stop = "test -d \"$BF_ENV_DATA\""
[environment]
health = 'curl -fsS "$BF_ENV_URL"'
url = "http://127.0.0.1:{port}/"
PROFILE
cat > "$BULLETFARM_RIG_DIR/serve.rb" <<'RUBY'
require 'socket'
server = TCPServer.new(ENV.fetch('BF_ENV_HOST'), Integer(ENV.fetch('BF_ENV_PORT')))
loop do
  sock = server.accept
  while (line = sock.gets) && line != "\r\n"; end
  body = ENV.fetch('BF_ENV_DATA')
  sock.write("HTTP/1.1 200 OK\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
  sock.close
end
RUBY
ruby --disable-gems -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$p" > "$BULLETFARM_CITY_DIR/.gc/bulletfarm/profiles/demo/confirmed.sha256"
git -C "$BULLETFARM_RIG_DIR" add .
git -C "$BULLETFARM_RIG_DIR" -c user.name=Demo -c user.email=demo@example.test commit -qm base
git -C "$BULLETFARM_RIG_DIR" push -q origin main
bf_worktree_run "$BULLETFARM_RIG_DIR" "$BULLETFARM_WORKTREE_BASE" example main "$(git -C "$BULLETFARM_RIG_DIR" rev-parse HEAD)" >/dev/null || exit 1
printf '[[rig]]\nname = "demo"\npath = "%s"\n' "$BULLETFARM_RIG_DIR" > "$BULLETFARM_CITY_DIR/.gc/site.toml"
export BF_ENV_FIXTURE_CLI="$T_ROOT/bin/bulletfarm"
cat > "$GC_BIN" <<'FAKE'
#!/bin/bash
city=""; rig=""
while [ "$1" = --city ] || [ "$1" = --rig ]; do
  case "$1" in --city) city="$2" ;; --rig) rig="$2" ;; esac
  shift 2
done
if [ "$1" = bulletfarm ]; then
  shift; exec "$BF_ENV_FIXTURE_CLI" --city "$city" --rig "$rig" "$@"
fi
if [ "$1" = version ]; then printf 'gc version 1.5.1\n'; exit 0; fi
[ "$1" = bd ] && [ "$2" = show ] || exit 1
printf '[{"id":"example","issue_type":"convoy","status":"%s","metadata":%s}]\n' "$(cat "$BULLETFARM_CITY_DIR/convoy-state")" \
  "$(cat "$BULLETFARM_CITY_DIR/convoy-meta" 2>/dev/null || echo '{}')"
FAKE
chmod +x "$GC_BIN"
printf open > "$BULLETFARM_CITY_DIR/convoy-state"
# The forge's answer for the run's change: forge-state, or no answer at all.
mkdir -p "$T_SCRATCH/bin"
cat > "$T_SCRATCH/bin/gh" <<'FAKE'
#!/bin/bash
[ -f "$BULLETFARM_CITY_DIR/forge-state" ] || exit 1
state="$(cat "$BULLETFARM_CITY_DIR/forge-state")"; merged=null
[ "$state" != merged ] || { state=closed; merged='"2026-11-30T11:00:00Z"'; }
printf 'HTTP/2.0 200 OK\nContent-Type: application/json\n\n'
printf '{"number":7,"title":"Example","state":"%s","merged_at":%s,"draft":true,"head":{"ref":"bulletfarm/run-example","sha":"1"},"base":{"ref":"main"},"html_url":"https://github.com/example-org/widgets/pull/7"}\n' "$state" "$merged"
FAKE
chmod +x "$T_SCRATCH/bin/gh"
export PATH="$T_SCRATCH/bin:$PATH" BF_FORGE_RETRIES=0 BF_FORGE_SLEEP=true
trap 't_stop_control_center; t_cleanup' EXIT
t_start_control_center "$BULLETFARM_CITY_DIR" demo || exit 1

action() { "$T_ROOT/bin/bulletfarm" env "$1" example --json; }
t_status "start confirmed build" 0 action start
url="$(jq -r .url <<< "$T_OUT")"
t_eq "healthy before return" running "$(jq -r .state <<< "$T_OUT")"
data="$(curl -fsS "$url")"
t_status "run data is private to the preview" 0 test -d "$data"
t_status "repeated start" 0 action start
t_eq "starts are idempotent" "$url" "$(jq -r .url <<< "$T_OUT")"
t_status "status" 0 action status
t_eq "inspect live build" "$url" "$(jq -r .url <<< "$T_OUT")"
t_status "a mismatched rig cannot stop this service preview" 1 env BULLETFARM_RIG=another "$T_ROOT/bin/bulletfarm" env stop example --json
t_eq "scope refusal retains the healthy preview" running "$(action status | jq -r .state)"
t_status "stop" 0 action stop
t_eq "stopped" stopped "$(jq -r .state <<< "$T_OUT")"
t_status "data removed after stop" 1 test -e "$data"
t_status "cannot connect after stop" 7 curl -fsS --max-time 2 "$url"
t_status "repeated stop" 0 action stop
wait_stopped() {
  local i state
  for ((i=0; i<80; i++)); do
    state="$(action status | jq -r .state)" || return 1
    [ "$state" != stopped ] || return 0
    sleep 0.1
  done
  return 1
}
t_status "restart test starts build" 0 action start
url="$(jq -r .url <<< "$T_OUT")"
printf changed > "$BULLETFARM_CITY_DIR/.gc/bulletfarm/environments/.service-boot"
t_status "service restart stops live build" 0 wait_stopped
t_status "restart releases port" 7 curl -fsS --max-time 2 "$url"
t_status "abort test starts build" 0 action start
url="$(jq -r .url <<< "$T_OUT")"
printf closed > "$BULLETFARM_CITY_DIR/convoy-state"
t_status "a closed convoy stops its build" 0 wait_stopped
t_status "a closed convoy releases port" 7 curl -fsS --max-time 2 "$url"
t_status "a closed run with no published change starts no build" 1 action start
# A finished feature: its change waits for review, its worktree is there.
published='{"bf.flow":"direct","bf.phase":"draft","bf.rig":"demo","bf.target":"main","bf.forge":"github","bf.forge_host":"github.com","bf.forge_repo":"example-org/widgets","bf.pr_number":"7","bf.pr_url":"https://github.com/example-org/widgets/pull/7","bf.published_head":"1111111111111111111111111111111111111111"'
printf '%s}' "$published" > "$BULLETFARM_CITY_DIR/convoy-meta"
printf open > "$BULLETFARM_CITY_DIR/forge-state"
t_status "a finished feature starts its local build" 0 action start
url="$(jq -r .url <<< "$T_OUT")"
sleep 7
t_eq "and keeps it running" running "$(action status | jq -r .state)"
t_status "its build answers" 0 curl -fsS "$url"
printf '%s,"bf.abort_requested":"true"}' "$published" > "$BULLETFARM_CITY_DIR/convoy-meta"
t_status "an aborted run stops its build" 0 wait_stopped
t_status "and starts none" 1 action start
t_contains "saying why" "the run was aborted" "$T_OUT"
printf '%s}' "$published" > "$BULLETFARM_CITY_DIR/convoy-meta"
printf merged > "$BULLETFARM_CITY_DIR/forge-state"
t_status "a merged feature has no local build" 1 action start
t_contains "says where to run it" "its change is merged; run the project from main instead" "$T_OUT"
rm -f "$BULLETFARM_CITY_DIR/forge-state"
t_status "an unreadable forge does not stop a local build" 0 action start
t_status "stop it" 0 action stop
git -C "$BULLETFARM_RIG_DIR" worktree move "$BULLETFARM_WORKTREE_BASE/example/run" "$T_SCRATCH/moved"
t_status "no build without a worktree" 1 action start
t_contains "says it was removed" "the run's worktree was removed" "$T_OUT"
git -C "$BULLETFARM_RIG_DIR" worktree move "$T_SCRATCH/moved" "$BULLETFARM_WORKTREE_BASE/example/run"
printf '\n# changed\n' >> "$BULLETFARM_WORKTREE_BASE/example/run/.bulletfarm/profile.toml"
t_status "changed profile requires confirmation" 1 action start
t_stop_control_center
t_status "offline preview CLI reports a transport failure" 2 action status
t_contains "explains how to recover" 'check the service' "$T_OUT"
t_done
