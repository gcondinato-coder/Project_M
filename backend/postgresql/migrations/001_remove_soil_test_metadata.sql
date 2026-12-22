-- Deploy the updated sync_soil_tests.php before running this migration.
-- Existing readings, identities, ownership and upload timestamps are retained.
BEGIN;

ALTER TABLE soil_tests
    DROP COLUMN IF EXISTS is_simulated,
    DROP COLUMN IF EXISTS recommendation_is_exact_match,
    DROP COLUMN IF EXISTS matched_parameter_count;

COMMIT;
