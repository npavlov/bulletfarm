#!/bin/bash
# tests/fixtures/forge/record.sh — capture one read-only forge response as a
# fixture for the fake CLI.
#
#   tests/fixtures/forge/record.sh github repos/cli/cli/pulls/1 /tmp/pr.http
#   tests/fixtures/forge/record.sh gitlab 'projects/gitlab-org%2Fcli/merge_requests/1' /tmp/mr.http [HOST]
#
# Only GET: recording never writes to a forge. The response keeps its status
# line and the headers lib/forge.sh reads (pagination, rate limits,
# Retry-After, Content-Type); the rest are dropped. An error response is
# recorded too: errors are fixtures like any other.
#
# The output is NOT ready to commit. Replace every real repository, user,
# email, URL, id and text with invented ones before it goes under
# tests/fixtures/forge/ (see docs/forge.md, "Recording fixtures").
set -u

if [ $# -lt 3 ]; then
  printf 'usage: record.sh github|gitlab ENDPOINT OUT_FILE [HOST]\n' >&2
  exit 2
fi
forge="$1" endpoint="$2" out="$3" host="${4:-}"
case "$forge" in
  github) cli=gh; host="${host:-github.com}" ;;
  gitlab) cli=glab; host="${host:-gitlab.com}" ;;
  *) printf 'record.sh: unknown forge %s\n' "$forge" >&2; exit 2 ;;
esac

tmp="$(mktemp "${TMPDIR:-/tmp}/bf-record.XXXXXX")" || exit 1
trap 'rm -f "$tmp"' EXIT
command "$cli" api -i -X GET --hostname "$host" "$endpoint" > "$tmp"
rc=$?

awk '
  NR == 1 { print; inh = 1; next }
  inh {
    sub(/\r$/, "")
    if ($0 == "") { print ""; inh = 0; next }
    name = tolower(substr($0, 1, index($0, ":") - 1))
    if (name ~ /^(content-type|link|retry-after|x-ratelimit-.*|ratelimit-.*|x-next-page|x-page|x-per-page|x-total|x-total-pages)$/) print
    next
  }
  { print }' "$tmp" > "$out"

printf 'record.sh: wrote %s (%s exit %s). Anonymize it before committing.\n' "$out" "$cli" "$rc" >&2
