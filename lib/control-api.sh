# shellcheck shell=bash
# lib/control-api.sh — operator verbs call the control center serving the
# selected city. See docs/cli.md, "Calling the control center".
#
#   bf_api_target                 choose and verify the control center (sets
#                                 BF_API_BASE); optional, bf_api_request
#                                 calls it, but a verb that calls it first
#                                 verifies once instead of once per request
#   bf_api_request METHOD /api/v1/PATH [JSON_BODY]
#
# Which control center: BULLETFARM_API_URL when set; else the address the
# city's control center recorded in <city>/.gc/bulletfarm/control-center.json;
# else http://127.0.0.1:7788. When a city is selected (--city, the
# environment, or the city around the current directory) the service must
# say it serves that city (GET /api/v1/context, cityPath) before any request
# is sent: another city's control center is refused, never used.

[ -n "${BF_CONTROL_API_SH:-}" ] && return 0
BF_CONTROL_API_SH=1

# shellcheck source=lib/city-dir.sh
. "$(dirname "${BASH_SOURCE[0]}")/city-dir.sh"

# The default service address; tests point it away from a live service.
BF_API_DEFAULT_URL="${BF_API_DEFAULT_URL:-http://127.0.0.1:7788}"

# _bf_api_city — the selected city's physical path, or nothing when no city
# is selected and none surrounds the current directory.
_bf_api_city() {
  local city
  if [ -n "${BULLETFARM_CITY_DIR:-}${GC_CITY_PATH:-}${GC_CITY:-}" ]; then
    city="$(bf_city_dir)" || return 2
  else
    city="$(bf_city_dir 2>/dev/null)" || return 0
  fi
  (cd -P "$city" && pwd)
}

# _bf_api_send BASE METHOD PATH [BODY] — one request; prints a 2xx body.
_bf_api_send() (
  local base="$1" method="$2" path="$3"
  local response status
  response="$(mktemp "${TMPDIR:-/tmp}/bf-api.XXXXXX")" || return 2
  trap 'rm -f "$response"' EXIT
  local opts=(--disable --silent --show-error --globoff --noproxy '*' --connect-timeout 3
    --max-time "${BF_API_TIMEOUT:-30}" --request "$method" --header 'Accept: application/json'
    --output "$response" --write-out '%{http_code}')
  if [ "$#" -eq 4 ]; then
    opts+=(--header 'Content-Type: application/json' --data-binary @-)
  fi
  if ! status="$(printf '%s' "${4:-}" | curl "${opts[@]}" -- "$base$path")"; then
    printf 'control center: request to %s failed; check the service and its listen address\n' "$base" >&2
    return 2
  fi
  case "$status" in
    2??) cat "$response" ;;
    *) printf 'control center: HTTP %s\n' "$status" >&2
       cat "$response" >&2
       return 1 ;;
  esac
)

bf_api_target() {
  local city base origin record context served served_real start code
  city="$(_bf_api_city)" || return 2
  if [ -n "${BF_API_BASE:-}" ] && [ "${BF_API_KEY:-}" = "$city|${BULLETFARM_API_URL:-}" ]; then
    return 0
  fi
  record="$city/.gc/bulletfarm/control-center.json"
  if [ -n "${BULLETFARM_API_URL:-}" ]; then
    base="$BULLETFARM_API_URL"; origin=env
  elif [ -n "$city" ] && [ -f "$record" ]; then
    base="$(jq -r '.url // empty' "$record" 2>/dev/null)"; origin=record
    if [ -z "$base" ]; then
      bf_err "control center: $record names no address; restart the control center of this city"
      return 2
    fi
  else
    base="$BF_API_DEFAULT_URL"; origin=default
  fi
  base="${base%/}"
  local pattern='^http://(127\.0\.0\.1|localhost|\[::1\])(:[0-9]{1,5})?$'
  if ! [[ "$base" =~ $pattern ]]; then
    case "$origin" in
      env) bf_err 'control center: BULLETFARM_API_URL must be a loopback HTTP origin' ;;
      *) bf_err "control center: the control center of $city answers on $base, not on loopback; select its loopback address with BULLETFARM_API_URL" ;;
    esac
    return 2
  fi
  if [ -n "$city" ]; then
    start="bulletfarm-cc service install -city $city, or bulletfarm-cc serve -city $city -listen 127.0.0.1:PORT beside another city's control center"
    code=0
    context="$(BF_API_TIMEOUT=15 _bf_api_send "$base" GET /api/v1/context 2>/dev/null)" || code=$?
    if [ "$code" = 2 ]; then
      case "$origin" in
        env) bf_err "control center: nothing answers on $base (BULLETFARM_API_URL); check the service and its listen address" ;;
        record) bf_err "control center: the control center of $city does not answer on $base, the address it recorded; start it with $start" ;;
        *) bf_err "control center: no control center serves the city $city: none recorded its address there and nothing answers on $base; start one with $start" ;;
      esac
      return 2
    fi
    served=""
    [ "$code" != 0 ] || served="$(jq -r '.cityPath // empty' <<< "$context" 2>/dev/null)"
    served_real=""
    [ -z "$served" ] || served_real="$(cd -P "$served" 2>/dev/null && pwd)"
    if [ -z "$served" ]; then
      bf_err "control center: the service on $base does not say which city it serves, so nothing was sent; select the control center of $city with BULLETFARM_API_URL, or start one with $start"
      return 2
    fi
    if [ "$served_real" != "$city" ]; then
      bf_err "control center: the control center on $base serves the city $served, not $city, so nothing was sent; start one for $city with $start, or select its loopback address with BULLETFARM_API_URL"
      return 2
    fi
  fi
  BF_API_BASE="$base"
  BF_API_KEY="$city|${BULLETFARM_API_URL:-}"
}

bf_api_request() {
  if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
    printf 'usage: bf_api_request METHOD /api/v1/PATH [JSON_BODY]\n' >&2
    return 2
  fi
  case "$2" in /api/v1/*) ;; *) printf 'control center: expected an /api/v1/ path\n' >&2; return 2 ;; esac
  case "$1" in GET|POST|PUT|PATCH|DELETE) ;; *) printf 'control center: unknown HTTP method\n' >&2; return 2 ;; esac
  bf_api_target || return $?
  _bf_api_send "$BF_API_BASE" "$@"
}
