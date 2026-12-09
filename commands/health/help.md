    bulletfarm health [--json]

Check the running control center and its connections to Gas City and SQLite.
Name the city it is attached to and the rig it serves (with --json, under
"context"), and how to serve another rig.
Show current database and artifact sizes, measured hourly growth, table/index
statistics when SQLite provides them, backups, and retention/maintenance state.
Unavailable measurements are reported explicitly, never as healthy zeroes.
The control center is the one serving the selected city (--city); see
"Calling the control center" in docs/cli.md.
Exit 0 means healthy, 1 means degraded, and 2 means no control center serving
the city can be reached.
