#!/usr/bin/env bash
# bulletfarm prices: published prices are offered with their source and saved only when named.
. "$(dirname "$0")/../helpers.sh"
t_scratch
mkdir -p "$T_SCRATCH/bin" "$T_SCRATCH/city"
touch "$T_SCRATCH/city/city.toml"
export BULLETFARM_CITY_DIR="$T_SCRATCH/city" BF_TEST_DIR="$T_SCRATCH"
cat > "$T_SCRATCH/bin/curl" <<'FAKE'
#!/bin/bash
output= method=GET body=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --output) output="$2"; shift 2 ;;
    --request|-X) method="$2"; shift 2 ;;
    --data|--data-binary|-d) body="$2"; shift 2 ;;
    --) shift; break ;;
    *) shift ;;
  esac
done
if [[ "${1:-}" == */api/v1/context ]]; then printf '{"cityPath":"%s"}' "$BULLETFARM_CITY_DIR" > "$output"; printf 200; exit 0; fi
[ "$body" != @- ] || body="$(cat)"
printf '%s %s\n' "$method" "${1:-}" > "$BF_TEST_DIR/request"
printf '%s' "$body" > "$BF_TEST_DIR/body"
price='{"model":"example-large","input":"4","output":"20","cacheRead":"0.2","cacheWrite":"5","cacheWrite1h":"8","source":"https://prices.example/list","asOf":"2026-03-01"}'
case "$method ${1:-}" in
  'GET '*/published) printf '{"models":[{"price":%s,"priceState":"missing"}],"withoutPrice":[{"model":"example-odd","reason":"Its price varies."}]}' "$price" > "$output" ;;
  'PUT '*) printf '%s' "$body" > "$output" ;;
  *) printf '[%s]' "$price" > "$output" ;;
esac
printf 200
FAKE
chmod +x "$T_SCRATCH/bin/curl"
export PATH="$T_SCRATCH/bin:$PATH"
bf="$T_ROOT/bin/bulletfarm"
t_status 'published prices' 0 "$bf" prices published
t_contains 'rates and state' "example-large	4	20	0.2	5	8	no price" "$T_OUT"
t_contains 'source and date' 'Source: https://prices.example/list, read 2026-03-01' "$T_OUT"
t_contains 'a model without one' 'No price: example-odd. Its price varies.' "$T_OUT"
t_contains 'how to save them' 'bulletfarm prices confirm example-large' "$T_OUT"
t_contains 'only read' 'GET ' "$(cat "$T_SCRATCH/request")"
t_status 'confirm names the models' 0 "$bf" prices confirm example-large example-small
t_contains 'saved through the API' 'POST ' "$(cat "$T_SCRATCH/request")"
t_eq 'the named models' '["example-large","example-small"]' "$(jq -c .models "$T_SCRATCH/body")"
t_status 'confirm without a model rejected' 2 "$bf" prices confirm
t_status 'one-hour rate' 0 "$bf" prices set example-large 4 20 0.2 5 8
t_eq 'sent' 8 "$(jq -r .cacheWrite1h "$T_SCRATCH/body")"
t_status 'without it' 0 "$bf" prices set example-large 4 20 0.2 5
t_eq 'left out' null "$(jq -r .cacheWrite1h "$T_SCRATCH/body")"
t_status 'list names the source' 0 "$bf" prices list
t_contains 'published' "https://prices.example/list	2026-03-01" "$T_OUT"
t_done
