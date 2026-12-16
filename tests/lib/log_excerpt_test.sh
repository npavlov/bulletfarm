# The log excerpt an agent reads: the failure, bounded, with credentials gone.
. "$(dirname "$0")/../helpers.sh"
excerpt() { ruby --disable-gems "$T_ROOT/lib/log-excerpt.rb" | jq -r .excerpt; }
fake="$(printf 'x%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24)"
while IFS='|' read -r name line want; do
  t_eq "$name" "$want" "$(printf '%s\n' "$line" | excerpt)"
done <<CASES
a GitHub token|pushed with ghp_$fake ok|pushed with [redacted] ok
a GitLab token|using glpat-$fake|using [redacted]
a URL with a login|fetch https://user:pass@example.org/x|fetch https://[redacted]@example.org/x
a header|Authorization: Basic dXNlcjpwYXNz|Authorization: [redacted]
a variable|export API_KEY="two words" done|export API_KEY=[redacted] done
JSON|{"client_secret": "abc", "port": 8080}|{"client_secret": [redacted], "port": 8080}
a flag|login --password hunter2 --host h|login --password [redacted] --host h
a file that is only named like one|token_test.go:45: want 3, got 4|token_test.go:45: want 3, got 4
a compiler message|storage.go:147:21: G115 integer overflow|storage.go:147:21: G115 integer overflow
CASES
begin='-----BEGIN RSA PRIVATE'; end='-----END RSA PRIVATE'
t_eq 'a key across lines' 'before
[redacted]
after' "$(printf 'before\n%s KEY-----\nabc\ndef\n%s KEY-----\nafter\n' "$begin" "$end" | excerpt)"
t_eq 'the end of a key that began earlier' '[redacted]
after' "$(printf 'abc\ndef\n%s KEY-----\nafter\n' "$end" | excerpt)"
long="$(awk 'BEGIN { for (i = 1; i <= 2000; i++) print "line " i; print "##[error]Process completed with exit code 2."; print "Post job cleanup." }' | ruby --disable-gems "$T_ROOT/lib/log-excerpt.rb")"
t_eq 'bounded, and says it was cut' '80 true line 1922' "$(jq -r '"\(.excerpt | split("\n") | length) \(.truncated) \(.excerpt | split("\n")[0])"' <<< "$long")"
t_eq 'ends at the failure' '##[error]Process completed with exit code 2.' "$(jq -r '.excerpt | split("\n")[-1]' <<< "$long")"
wide="$(awk 'BEGIN { for (i = 1; i <= 60; i++) { s = ""; for (j = 0; j < 90; j++) s = s "abcdefgh "; print s } }' | ruby --disable-gems "$T_ROOT/lib/log-excerpt.rb")"
t_eq 'at most 8 KiB' yes "$([ "$(jq -r .excerpt <<< "$wide" | wc -c)" -le 8193 ] && echo yes)"
t_eq 'an empty log' '{"excerpt":"","truncated":false}' "$(ruby --disable-gems "$T_ROOT/lib/log-excerpt.rb" < /dev/null)"
t_eq 'bytes that are not text' 'ok' "$(printf '\377\376ok\n' | excerpt)"
t_done
