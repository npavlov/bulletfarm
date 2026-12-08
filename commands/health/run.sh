#!/usr/bin/env bash
set -eu
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$dir/../../lib/cli.sh"
. "$dir/../../lib/control-api.sh"
bf_cli_parse "$@" || exit 2
set -- ${BF_ARGS[@]+"${BF_ARGS[@]}"}
[ "$BF_HELP" = 0 ] || { cat "$dir/help.md"; exit 0; }
[ "$#" -eq 0 ] || { cat "$dir/help.md" >&2; exit 2; }
result="$(bf_api_request GET /api/v1/health)"
if [ "$BF_JSON" = 1 ]; then
  printf '%s\n' "$result"
else
  jq -r 'def dependency($name): [$name, (if .ok then "ok" else "degraded" end), .version, .detail] | map(select(. != null and . != "")) | join("  ");
    def growth: if .available then "measured \(.deltaBytes) bytes across \(.samples) samples" else .detail end;
    "Control center  \(.status)  \(.version)", (.gc | dependency("Gas City")), (.city // empty | dependency("Gas City reads")), (.store | dependency("SQLite")),
    "Storage  \(.storage.status)  \(.storage.checkedAt)",
    (if .storage.database.status == "ok" then "Database  \(.storage.database.sizeBytes) bytes total  \(.storage.database.mainBytes) main  \(.storage.database.walBytes) WAL  schema \(.storage.database.schemaVersion)"
     else "Database  \(.storage.database.status)  measurements unavailable  \(.storage.database.detail)" end),
    "Database growth  \(.storage.database.growth | growth)",
    "Table/index sizes  \(.storage.database.objectsStatus)  \(.storage.database.objectsDetail // "")",
    (.storage.artifacts.groups[] | if .status == "ok" then "\(.label)  \(.status)  \(.sizeBytes) bytes  \(.files) files  growth: \(.growth | growth)"
     else "\(.label)  \(.status)  measurements unavailable  \(.detail)" end),
    (if (.storage.artifacts.groups[] | select(.id == "backups") | .status) == "ok"
     then "Backups  \(.storage.maintenance.backupCount) files  \(.storage.maintenance.backupsBytes) bytes  latest: \(.storage.maintenance.lastBackupAt // "none")"
     else "Backups  measurements unavailable" end),
    "History retention  \(.storage.maintenance.historyRetention)",
    "Sample retention  \(.storage.maintenance.sampleRetention)",
    "Log rotation  \(.storage.maintenance.logRotation)"' <<< "$result"
fi
jq -e '.status == "ok"' <<< "$result" >/dev/null
