#!/bin/bash
# tests/fixtures/forge/fake-cli.sh — a stand-in for `gh api` / `glab api`
# that replays recorded responses. Linked as `gh` and `glab` into a directory
# put first on PATH by the forge contract test; no network is touched.
#
#   BF_FAKE_DIR       fixture directory of one forge: a `routes` file and the
#                     response files it names
#   BF_FAKE_STATE     writable directory: call log and sequence counters
#   BF_FAKE_SCENARIO  optional; routes tagged @<scenario> win over untagged ones
#
# routes, one per line ('#' starts a comment):
#   [@scenario] METHOD ENDPOINT RESPONSE [RESPONSE...]
# ENDPOINT is matched exactly, query string included. With several responses
# the first call gets the first, the next call the next; the last repeats.
#
# A response file *.http is printed as the CLI prints it with -i (status line,
# headers, blank line, body); the fake exits 1 when the status is >= 400, as
# the real CLIs do. A *.stderr file is printed on stderr with exit 1: the CLI
# failing before any HTTP response (no login, no network).
#
# Every call is logged as "N METHOD ENDPOINT" in $BF_FAKE_STATE/calls, and a
# request body sent with --input is kept as $BF_FAKE_STATE/body.N.json.
set -u

method=GET endpoint="" input="" escapes=""
[ "${1:-}" = api ] && shift
while [ $# -gt 0 ]; do
  case "$1" in
    -X|--method) method="$2"; shift 2 ;;
    --hostname|-H|--header) shift 2 ;;
    --input) input="$2"; shift 2 ;;
    -i|--include) shift ;;
    --allow-escape-sequences) escapes=1; shift ;;
    -*) printf 'fake-cli: unsupported flag %s\n' "$1" >&2; exit 98 ;;
    *) endpoint="$1"; shift ;;
  esac
done

state="${BF_FAKE_STATE:?BF_FAKE_STATE not set}"
dir="${BF_FAKE_DIR:?BF_FAKE_DIR not set}"
n=$(( $(wc -l < "$state/calls" 2>/dev/null || echo 0) + 1 ))
printf '%s %s %s\n' "$n" "$method" "$endpoint" >> "$state/calls"
[ -n "$input" ] && cp -f "$input" "$state/body.$n.json"

route="$(awk -v sc="${BF_FAKE_SCENARIO:-}" -v m="$method" -v e="$endpoint" '
  /^[[:space:]]*(#|$)/ { next }
  {
    tag = ""
    if ($1 ~ /^@/) { tag = substr($1, 2); $1 = ""; $0 = $0; }
    if ($1 != m || $2 != e) next
    files = $3; for (i = 4; i <= NF; i++) files = files " " $i
    if (tag != "" && tag == sc && tagged == "") tagged = NR " " files
    if (tag == "" && plain == "") plain = NR " " files
  }
  END { if (tagged != "") print tagged; else if (plain != "") print plain }' "$dir/routes")"

if [ -z "$route" ]; then
  printf 'fake-cli: no route for %s %s (scenario %s)\n' "$method" "$endpoint" "${BF_FAKE_SCENARIO:-none}" >&2
  exit 99
fi

set -- $route
key="$1"; shift
seen="$(cat "$state/seq.$key" 2>/dev/null || echo 0)"
printf '%s\n' "$((seen + 1))" > "$state/seq.$key"
idx=$((seen + 1))
[ "$idx" -gt $# ] && idx=$#
eval "resp=\${$idx}"

case "$resp" in
  *.stderr) cat "$dir/$resp" >&2; exit 1 ;;
esac
# gh 2.105 prints the headers, then refuses a body with terminal codes.
if [ -z "$escapes" ] && LC_ALL=C grep -q "$(printf '\033')" "$dir/$resp"; then
  sed '/^[[:space:]]*$/q' "$dir/$resp"
  echo 'the response contains terminal escape sequences; pass --allow-escape-sequences to output it anyway' >&2
  exit 1
fi
cat "$dir/$resp"
status="$(head -n 1 "$dir/$resp" | awk '{ print $2 }')"
[ "${status:-0}" -ge 400 ] && exit 1
exit 0
