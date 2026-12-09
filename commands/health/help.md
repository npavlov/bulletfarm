    bulletfarm health [--json]

Check the running control center and its connections to Gas City and SQLite.
Name the city it is attached to and the rig it serves (with --json, under
"context"), and how to serve another rig.
Show current database and artifact sizes, measured hourly growth, table/index
statistics when SQLite provides them, backups, and retention/maintenance state.
Unavailable measurements are reported explicitly, never as healthy zeroes.
Set BULLETFARM_API_URL to select a service on another loopback port.
Exit 0 means healthy, 1 means degraded, and 2 means the service is unreachable.
