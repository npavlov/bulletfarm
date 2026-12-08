Usage: bulletfarm tokens [--group day|track|role|model|run|unit] [--run ID] [--from DAY] [--to DAY] [--json]
       bulletfarm tokens report [RUN] [--json]

Group by run to rank pipeline runs and reviews; select a run to inspect units.
--from and --to (UTC days, YYYY-MM-DD, both included) limit the dates. The usage verb accepts the same options. `report` shows formula totals; add RUN
for agent attempts, elapsed execution and observable handoff waiting.
