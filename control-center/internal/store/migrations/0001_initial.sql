-- Derived data only. Live state (what is running, what is open) belongs to
-- Gas City and beads; these tables record history and analytics computed
-- from it. Every row is keyed to the bead or session it was derived from,
-- so it can always be traced back and recomputed.

-- A run: one convoy. id is the convoy bead id.
CREATE TABLE runs (
    id          TEXT PRIMARY KEY,             -- source: convoy bead id
    rig         TEXT NOT NULL DEFAULT '',
    title       TEXT NOT NULL DEFAULT '',
    formula     TEXT NOT NULL DEFAULT '',
    mode        TEXT NOT NULL DEFAULT '',     -- manual | automatic
    outcome     TEXT NOT NULL DEFAULT '',     -- final disposition once harvested
    started_at  TEXT,                         -- RFC 3339, UTC
    finished_at TEXT,
    recorded_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

-- A unit: one step bead of a run.
CREATE TABLE units (
    id          TEXT PRIMARY KEY,             -- source: step bead id
    run_id      TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
    step_ref    TEXT NOT NULL DEFAULT '',
    role        TEXT NOT NULL DEFAULT '',
    tier        TEXT NOT NULL DEFAULT '',
    attempts    INTEGER NOT NULL DEFAULT 0,
    outcome     TEXT NOT NULL DEFAULT '',
    started_at  TEXT,
    finished_at TEXT,
    recorded_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
CREATE INDEX units_run_id ON units(run_id);

-- Token usage, attributed run -> unit -> role -> model. One row per usage
-- record read from a harness session; source_ref identifies that record
-- within the session so re-reading a transcript never double counts.
CREATE TABLE token_usage (
    id                 INTEGER PRIMARY KEY,
    session_id         TEXT NOT NULL,         -- source: harness session id
    source_ref         TEXT NOT NULL,         -- record id within the session
    run_id             TEXT NOT NULL DEFAULT '',   -- convoy bead id, if known
    unit_id            TEXT NOT NULL DEFAULT '',   -- step bead id, if known
    role               TEXT NOT NULL DEFAULT '',
    harness            TEXT NOT NULL DEFAULT '',   -- claude | codex
    provider           TEXT NOT NULL DEFAULT '',
    model              TEXT NOT NULL DEFAULT '',
    input_tokens       INTEGER NOT NULL DEFAULT 0,
    output_tokens      INTEGER NOT NULL DEFAULT 0,
    cache_read_tokens  INTEGER NOT NULL DEFAULT 0,
    cache_write_tokens INTEGER NOT NULL DEFAULT 0,
    cost_microusd      INTEGER NOT NULL DEFAULT 0,
    occurred_at        TEXT NOT NULL,
    UNIQUE (session_id, source_ref)
);
CREATE INDEX token_usage_run ON token_usage(run_id, unit_id);
CREATE INDEX token_usage_occurred ON token_usage(occurred_at);

-- Review history (Witness). id is the review's bead id.
CREATE TABLE reviews (
    id             TEXT PRIMARY KEY,          -- source: review bead id
    order_name     TEXT NOT NULL DEFAULT '',
    forge          TEXT NOT NULL DEFAULT '',  -- github | gitlab
    repository     TEXT NOT NULL DEFAULT '',
    change_number  INTEGER NOT NULL DEFAULT 0,
    head_sha       TEXT NOT NULL DEFAULT '',
    verdict        TEXT NOT NULL DEFAULT '',
    findings_count INTEGER NOT NULL DEFAULT 0,
    posted         INTEGER NOT NULL DEFAULT 0, -- 0 for report-only
    reviewed_at    TEXT,
    recorded_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
CREATE INDEX reviews_repository ON reviews(forge, repository, change_number);

-- Paired devices. Not derived from a bead: the control center is the only
-- place pairing happens, and id is the device id issued at pairing. Only a
-- hash of the device token is stored.
CREATE TABLE devices (
    id           TEXT PRIMARY KEY,
    name         TEXT NOT NULL DEFAULT '',
    token_hash   BLOB NOT NULL UNIQUE,
    paired_at    TEXT NOT NULL,
    last_seen_at TEXT,
    revoked_at   TEXT
);
