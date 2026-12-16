#!/usr/bin/env bash
# lib/dolt-cleanup.sh — the order dolt-cleanup: what gc 1.5.1's formula
# mol-dog-stale-db does, with the same limits. A dry run decides. Anything
# doubtful (an error, a database name that cannot be dropped safely, a
# blocker, more than MAX_DATABASES candidates) stops before a change, and the
# failed order shows in `bulletfarm order scheduled`, gc's order history and
# the panel. gc decides what is stale: test databases no rig uses, and dolt
# servers whose working directory or configuration is gone.
set -uo pipefail
MAX_DATABASES=20
gc="${GC_BIN:-gc}"
die() { printf 'dolt-cleanup: %s\n' "$*" >&2; exit 1; }
report() { jq -er "select(.schema == \"gc.dolt.cleanup.v1\") | $1" <<< "$result" 2>/dev/null; }

result="$("$gc" dolt-cleanup --json --probe)" || die "gc's dry run failed, so nothing was cleaned; run: gc dolt-cleanup --probe"
doubts="$(report '[.errors[]?.error, .force_blockers[]?.error, (.dropped.skipped[]? | select(.reason == "invalid-identifier") | "unsafe database name \(.name)")] | join("; ")')" ||
  die "gc answered the dry run with something else than its gc.dolt.cleanup.v1 report; nothing was cleaned"
[ -z "$doubts" ] || die "nothing was cleaned: $doubts"
found="$(report '"\(.dropped.count) \(.reaped.targets | length) \(.summary.bytes_freed_disk)"')" || die "cannot read gc's dry run; nothing was cleaned"
read -r databases processes bytes <<< "$found"
if [ "$databases" -eq 0 ] && [ "$processes" -eq 0 ] && [ "$bytes" -le 0 ]; then echo 'dolt-cleanup: nothing stale'; exit 0; fi
[ "$databases" -le "$MAX_DATABASES" ] ||
  die "$databases stale databases are more than the $MAX_DATABASES this order removes on its own; look at gc dolt-cleanup --probe, then run it with --force --max-orphan-dbs $databases"
result="$("$gc" dolt-cleanup --json --probe --force --max-orphan-dbs "$MAX_DATABASES")" || die "gc refused the cleanup; run: gc dolt-cleanup --probe"
errors="$(report '[.errors[]?.error] | join("; ")')" || die "cannot read gc's cleanup report"
[ -z "$errors" ] || die "the cleanup had errors: $errors"
report '"dolt-cleanup: removed \(.dropped.count) databases and \(.reaped.count) processes"'
