-- The part of cache_write_tokens written to a one-hour prompt cache, which
-- costs more than a five-minute one. NULL when the harness did not record how
-- long the cache lives: such a response stays unpriced where the two rates
-- differ, instead of being costed at a guess.
ALTER TABLE token_usage ADD COLUMN cache_write_1h_tokens INTEGER
    CHECK (cache_write_1h_tokens >= 0);

-- Read every transcript still on disk once more to fill it, as migration 0010
-- did for the effort.
UPDATE usage_transcripts SET modified_at = '0001-01-01T00:00:00Z' WHERE final <> 0 AND path <> '';
