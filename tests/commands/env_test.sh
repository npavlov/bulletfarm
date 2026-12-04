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
bf_worktree_run "$BULLETFARM_RIG_DIR" "$BULLETFARM_WORKTREE_BASE" example main >/dev/null || exit 1
cat > "$GC_BIN" <<'FAKE'
#!/bin/bash
printf '[{"id":"example","issue_type":"convoy","status":"open"}]\n'
FAKE
chmod +x "$GC_BIN"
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
t_status "stop" 0 action stop
t_eq "stopped" stopped "$(jq -r .state <<< "$T_OUT")"
t_status "data removed after stop" 1 test -e "$data"
t_status "cannot connect after stop" 7 curl -fsS --max-time 2 "$url"
t_status "repeated stop" 0 action stop
printf '\n# changed\n' >> "$BULLETFARM_WORKTREE_BASE/example/run/.bulletfarm/profile.toml"
t_status "changed profile requires confirmation" 1 action start
t_done
