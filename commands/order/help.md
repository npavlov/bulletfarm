Manage Code Review review orders in a city.

    bulletfarm order list [--paused-only] [--json]
    bulletfarm order list --activity [--json]
    bulletfarm order scheduled [--json]
    bulletfarm order create NAME --forge github|gitlab --repository OWNER/PROJECT
    bulletfarm order create NAME --file PATH
    bulletfarm order edit NAME --file PATH
    bulletfarm order create|edit NAME --settings JSON
    bulletfarm order enable NAME
    bulletfarm order disable NAME
    bulletfarm order remove NAME

NAME includes the review- prefix. Create starts disabled. A file supplies the
full order TOML described in docs/orders.md. Edit preserves the current enabled
state. Enable and disable change it explicitly. Gas City reloads order files
on its next scan. List shows all configured Code Review watches, including disabled
watches. Use --paused-only to inspect automatic pauses. --activity asks the
control center for each automation's last run (time, outcome, run id), read
from the rig's beads. Scheduled shows the city's native order list with its active triggers.

The JSON object takes forge, repository and optional watch settings, filters
and caps with the same field names and values as the order file.
