-- Removes only the disposable fixture created by seed_index_fixture.sql.
BEGIN;
DELETE FROM "Tournaments" WHERE "Id" LIKE 'db-index-fixture-tournament-%';
DELETE FROM "Teams" WHERE "Id" LIKE 'db-index-fixture-team-%';
COMMIT;
