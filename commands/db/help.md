    bulletfarm --city CITY db backup DESTINATION
    bulletfarm --city CITY db reset

Backup writes a consistent SQLite snapshot to a new local file, including
device registrations. Reset clears derived run, unit, usage and review data.
Paired devices and the authoritative gc/bead stores are preserved.
The service reimports available history on its next import pass.
