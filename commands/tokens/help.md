Usage: bulletfarm tokens [--group day|track|role|model|effort|run|unit] [--run ID] [--from DAY] [--to DAY] [--effort LEVEL] [--json]
       bulletfarm tokens report [RUN] [--json]

Group by run to rank pipeline runs and reviews; select a run to inspect units.
--from and --to (UTC days, YYYY-MM-DD, both included) limit the dates; --effort
LEVEL (or `unrecorded`) limits the responses to one recorded reasoning effort. The usage verb accepts the same options. `report` shows formula totals; add RUN for its agent attempts and, once it has
finished, the time of each step: agent work, gates, waiting for gc and waiting
for a person.
