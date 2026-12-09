Usage: bulletfarm usage [--group day|track|role|model|run|unit] [--run ID] [--from DAY] [--to DAY] [--json]
       bulletfarm usage report [RUN] [--json]

Dates use UTC. --from and --to (YYYY-MM-DD, both included) limit the spend to
those days; leave either out for an open range. Group by run to rank runs and Code Review reviews by cost, or
select a run and group by unit to see its individual assignments. Role and unit
groups list a session's responses outside its claimed step (session start, the
closing turn) on their own line, marked "(session overhead)".

`report` reconciles formula executions. Select RUN to see every participating
attempt, role and model, including retries and attempts with missing telemetry.
Handoff waiting is claim-to-first-response time, not a token-based reread cost.
