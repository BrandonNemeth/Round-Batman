-- Run after seed_index_fixture.sql on the isolated benchmark database.
-- The first recent-match plan uses normal PostgreSQL index selection.
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM "Matches"
WHERE "TournamentId" = 'db-index-fixture-tournament-001'
  AND "CompletedAt" IS NOT NULL
ORDER BY "CompletedAt" DESC, "Id"
LIMIT 20;

-- Diagnostic comparison only: force a sequential scan in this psql session.
SET enable_indexscan = off;
SET enable_bitmapscan = off;
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM "Matches"
WHERE "TournamentId" = 'db-index-fixture-tournament-001'
  AND "CompletedAt" IS NOT NULL
ORDER BY "CompletedAt" DESC, "Id"
LIMIT 20;
RESET enable_bitmapscan;
RESET enable_indexscan;

EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM "Matches"
WHERE "TournamentId" = 'db-index-fixture-tournament-001'
  AND "GroupId" = 'db-index-fixture-group-001';

EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM "Matches"
WHERE "TournamentId" = 'db-index-fixture-tournament-001'
  AND "Stage" = 'GROUP'
  AND "Round" = 1;

EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM "Tournaments"
ORDER BY "Name";
