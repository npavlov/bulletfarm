-- The reasoning effort a response was made with, as the harness recorded it:
-- Claude Code's effort on the assistant record, Codex's turn_context effort.
-- Empty when the transcript recorded none. Guzzoline groups and filters by it
-- next to the model, and the Agents view shows a session's latest one.
ALTER TABLE token_usage ADD COLUMN effort TEXT NOT NULL DEFAULT '';

-- Read every transcript still on disk once more so responses recorded before
-- this column gain their effort. A final import is skipped only while the
-- transcript's size and modification time are unchanged; no transcript was
-- modified at the zero time, so each one is read again at the next import,
-- while a transcript deleted since keeps its recorded usage as before.
UPDATE usage_transcripts SET modified_at = '0001-01-01T00:00:00Z' WHERE final <> 0 AND path <> '';
