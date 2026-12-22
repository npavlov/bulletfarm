-- Where a finished run's time went: agents, gates, waiting for gc and waiting
-- for a person, for the run and each step. Derived from the run's step beads
-- and gate times once it has finished, and kept here because gc removes those
-- beads later. finished_at is the finish it was derived for: a run that was
-- reopened by a rework and finished again is derived again.
CREATE TABLE run_timings (
    run_id      TEXT PRIMARY KEY,             -- source: run convoy or review bead id
    finished_at TEXT NOT NULL,
    timing      TEXT NOT NULL                 -- JSON: RunTiming of api/openapi.yaml
);
