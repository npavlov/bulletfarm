-- The original review bead and workflow provide these fields on re-import.
ALTER TABLE reviews ADD COLUMN host TEXT NOT NULL DEFAULT '';
ALTER TABLE reviews ADD COLUMN lanes TEXT NOT NULL DEFAULT '[]';
ALTER TABLE reviews ADD COLUMN convoy_id TEXT NOT NULL DEFAULT '';
CREATE INDEX reviews_recent ON reviews(julianday(coalesce(nullif(reviewed_at,''), recorded_at)) DESC, id DESC);
