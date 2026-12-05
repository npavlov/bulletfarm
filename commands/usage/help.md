Usage: bulletfarm usage [--group day|track|role|model|run|unit] [--run ID] [--json]
       bulletfarm usage report [RUN] [--json]

Dates use UTC. Group by run to rank runs and Code Review reviews by cost, or
select a run and group by unit to see its individual assignments.

`report` reconciles formula executions. Select RUN to see every participating
attempt, role and model, including retries and attempts with missing telemetry.
Handoff waiting is claim-to-first-response time, not a token-based reread cost.
