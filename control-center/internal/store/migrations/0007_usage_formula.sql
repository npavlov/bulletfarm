-- The formula of the workflow a claimed attempt belongs to: its root bead's
-- gc.formula_name. A run executes several formulas (design, design review,
-- specialist crews, integration), so Guzzoline groups spend by the formula
-- each attempt ran in rather than by one formula per run. Empty when the
-- root names none; the run's own formula is used then. NULL marks an attempt
-- recorded before this column: the importer fills it once from the claims gc
-- still holds, without reading the session's transcript again.
ALTER TABLE usage_attempts ADD COLUMN formula TEXT;
