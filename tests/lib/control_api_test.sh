. "$(dirname "$0")/../helpers.sh"
. "$T_ROOT/lib/control-api.sh"
t_scratch
# Serve an actual HTTP response with an ephemeral loopback listener.
ruby -rsocket -e '
  server = TCPServer.new("127.0.0.1", 0)
  File.write(ARGV[0], server.addr[1])
  loop do
    client = server.accept
    method, path = client.gets.split
    len = 0
    while (line = client.gets) && line != "\r\n"
      len = $1.to_i if line =~ /^Content-Length: (\d+)/i
    end
    body = len > 0 ? client.read(len) : "{}"
    status = path == "/api/v1/refuse" ? "403 Forbidden" : "200 OK"
    client.write("HTTP/1.1 #{status}\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
    client.close
  end' "$T_SCRATCH/port" &
server_pid=$!
trap 'kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; t_cleanup' EXIT
for ((i=0; i<100; i++)); do [ -s "$T_SCRATCH/port" ] && break; sleep 0.05; done
BULLETFARM_API_URL="http://127.0.0.1:$(cat "$T_SCRATCH/port")"
t_status "post JSON to local service" 0 bf_api_request POST /api/v1/network '{"listen":"localhost"}'
t_eq "body reaches service verbatim" '{"listen":"localhost"}' "$T_OUT"
t_status "HTTP refusal" 1 bf_api_request GET /api/v1/refuse
t_contains "status code in diagnostic" 'HTTP 403' "$T_OUT"
kill "$server_pid"
wait "$server_pid" 2>/dev/null || true
trap 't_cleanup' EXIT
t_status "service offline" 2 bf_api_request GET /api/v1/health
t_contains "offline diagnostic" 'check the service' "$T_OUT"
BULLETFARM_API_URL=http://example.org
t_status "local API requires loopback" 2 bf_api_request GET /api/v1/health
t_done
