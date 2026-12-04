-- Older observations have no recorded tier. Keep that distinct from a
-- standard-tier session so a later import can fill it from the assignment.
ALTER TABLE token_usage ADD COLUMN tier TEXT NOT NULL DEFAULT ''
    CHECK (tier IN ('', 'strong', 'standard', 'cheap'));
