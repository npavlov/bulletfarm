-- Derived, bounded observations for the Health workspace. These samples do
-- not replace live state in gc or beads and survive a derived-history reset.
CREATE TABLE storage_samples (
    sampled_at     TEXT PRIMARY KEY,          -- RFC 3339, UTC, minute precision
    database_bytes INTEGER NOT NULL CHECK (database_bytes >= 0),
    runtime_bytes  INTEGER NOT NULL CHECK (runtime_bytes >= 0),
    session_bytes  INTEGER NOT NULL CHECK (session_bytes >= 0),
    log_bytes      INTEGER NOT NULL CHECK (log_bytes >= 0),
    backup_bytes   INTEGER NOT NULL CHECK (backup_bytes >= 0)
);
