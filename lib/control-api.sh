# shellcheck shell=bash
# Call the local control center. HTTP refusals return 1, transport errors 2.
bf_api_request() (
  if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
    printf 'usage: bf_api_request METHOD /api/v1/PATH [JSON_BODY]\n' >&2
    return 2
  fi
  local method="$1" path="$2" base="${BULLETFARM_API_URL:-http://127.0.0.1:7788}"
  local pattern='^http://(127\.0\.0\.1|localhost|\[::1\])(:[0-9]{1,5})?$'
  base="${base%/}"
  if ! [[ "$base" =~ $pattern ]]; then
    printf 'control center: BULLETFARM_API_URL must be a loopback HTTP origin\n' >&2
    return 2
  fi
  case "$path" in /api/v1/*) ;; *) printf 'control center: expected an /api/v1/ path\n' >&2; return 2 ;; esac
  case "$method" in GET|POST|PUT|PATCH|DELETE) ;; *) printf 'control center: unknown HTTP method\n' >&2; return 2 ;; esac

  local response status
  response="$(mktemp "${TMPDIR:-/tmp}/bf-api.XXXXXX")" || return 2
  trap 'rm -f "$response"' EXIT
  local opts=(--disable --silent --show-error --globoff --noproxy '*' --connect-timeout 3
    --max-time "${BF_API_TIMEOUT:-30}" --request "$method" --header 'Accept: application/json'
    --output "$response" --write-out '%{http_code}')
  if [ "$#" -eq 3 ]; then
    opts+=(--header 'Content-Type: application/json' --data-binary @-)
  fi
  if ! status="$(printf '%s' "${3:-}" | curl "${opts[@]}" -- "$base$path")"; then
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
