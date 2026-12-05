-- A claimed bead identifies one attempt, including a retry in a reused
-- session. Usage collected before attempt tracking remains visible with an
-- empty attempt_id rather than being reassigned retrospectively.
ALTER TABLE token_usage ADD COLUMN attempt_id TEXT NOT NULL DEFAULT '';
CREATE INDEX token_usage_attempt ON token_usage(attempt_id);

-- Claim timing is derived from gc/beads. It survives transcript cleanup and
-- makes attempts with no observable response explicit in usage reports.
CREATE TABLE usage_attempts (
    id          TEXT PRIMARY KEY,             -- claimed iteration bead id
    session_id  TEXT NOT NULL,
    run_id      TEXT NOT NULL DEFAULT '',
    unit_id     TEXT NOT NULL DEFAULT '',
    role        TEXT NOT NULL DEFAULT '',
    tier        TEXT NOT NULL DEFAULT '',
    claimed_at  TEXT NOT NULL,
    closed_at   TEXT
);
CREATE INDEX usage_attempts_run ON usage_attempts(run_id, unit_id);
CREATE INDEX usage_attempts_session ON usage_attempts(session_id, claimed_at);
