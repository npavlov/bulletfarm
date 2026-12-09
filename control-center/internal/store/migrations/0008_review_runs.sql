-- A Code Review run is its review bead (bf.review_id), the ID the panel, CLI
-- and MCP show. Its steps' bf.run_id names the convoy gc cooked the review
-- workflow from, and the importer used to record their usage under that
-- convoy, so a review's own ID showed no usage. Move what was recorded under
-- the convoy of a review in the history to that review.
UPDATE token_usage SET run_id=(SELECT min(r.id) FROM reviews r WHERE r.convoy_id=token_usage.run_id)
    WHERE run_id<>'' AND run_id IN (SELECT convoy_id FROM reviews WHERE convoy_id<>'');
UPDATE usage_attempts SET run_id=(SELECT min(r.id) FROM reviews r WHERE r.convoy_id=usage_attempts.run_id)
    WHERE run_id<>'' AND run_id IN (SELECT convoy_id FROM reviews WHERE convoy_id<>'');

-- 1 marks an attempt whose run is read from its claim again. The importer
-- reads the claims of a marked session once, records each attempt's run and
-- moves the attempt's usage with it, without reading the transcript again;
-- an attempt whose claim is gone keeps its run. Marked here: the Code Review
-- attempts that are not yet under a review in the history.
ALTER TABLE usage_attempts ADD COLUMN reattribute INTEGER NOT NULL DEFAULT 0;
UPDATE usage_attempts SET reattribute=1
    WHERE (role GLOB 'review-*' OR role GLOB 'reviewer*') AND run_id NOT IN (SELECT id FROM reviews);
