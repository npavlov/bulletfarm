-- The transcript last imported for each gc session. A closed session whose
-- transcript has not changed since its final import is not read again, so
-- the importer keeps every ended session in scope without re-reading the
-- whole history each minute. Derived data: a reset clears it with the usage.
CREATE TABLE usage_transcripts (
    session_id  TEXT PRIMARY KEY,
    path        TEXT NOT NULL,
    size        INTEGER NOT NULL CHECK (size >= 0),
    modified_at TEXT NOT NULL,                -- RFC 3339, UTC, nanoseconds
    final       INTEGER NOT NULL DEFAULT 0,   -- 1 once imported after the session closed
    imported_at TEXT NOT NULL
);
