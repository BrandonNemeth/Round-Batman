-- Disposable PostgreSQL fixture for index-plan analysis.
-- Creates 100 valid 32-team Round Robin tournaments and 49,600 completed matches.
-- Run only against the isolated benchmark database; remove with cleanup_index_fixture.sql.

BEGIN;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM "Tournaments" WHERE "Id" LIKE 'db-index-fixture-tournament-%')
       OR EXISTS (SELECT 1 FROM "Teams" WHERE "Id" LIKE 'db-index-fixture-team-%') THEN
        RAISE EXCEPTION 'db-index-fixture rows already exist; clean them up before reseeding';
    END IF;
END $$;

INSERT INTO "Tournaments"
    ("Id", "Name", "Format_MaxTeamsPerGroup", "Format_NumberOfGroups", "Format_Type", "ChampionTeamId")
SELECT
    'db-index-fixture-tournament-' || lpad(tournament_no::text, 3, '0'),
    'DB Index Fixture Tournament ' || lpad(tournament_no::text, 3, '0'),
    32,
    1,
    'ROUND_ROBIN',
    NULL
FROM generate_series(1, 100) AS gs(tournament_no);

INSERT INTO "Teams" ("Id", "Name")
SELECT
    'db-index-fixture-team-' || lpad(tournament_no::text, 3, '0') || '-' || lpad(team_no::text, 2, '0'),
    'DB Index Fixture Team ' || lpad(tournament_no::text, 3, '0') || '-' || lpad(team_no::text, 2, '0')
FROM generate_series(1, 100) AS gs(tournament_no)
CROSS JOIN generate_series(1, 32) AS ts(team_no);

INSERT INTO "Groups" ("Id", "Name", "TournamentId")
SELECT
    'db-index-fixture-group-' || lpad(tournament_no::text, 3, '0'),
    'DB Index Fixture Group ' || lpad(tournament_no::text, 3, '0'),
    'db-index-fixture-tournament-' || lpad(tournament_no::text, 3, '0')
FROM generate_series(1, 100) AS gs(tournament_no);

INSERT INTO "GroupTeams" ("GroupId", "TeamsId")
SELECT
    'db-index-fixture-group-' || lpad(tournament_no::text, 3, '0'),
    'db-index-fixture-team-' || lpad(tournament_no::text, 3, '0') || '-' || lpad(team_no::text, 2, '0')
FROM generate_series(1, 100) AS gs(tournament_no)
CROSS JOIN generate_series(1, 32) AS ts(team_no);

INSERT INTO "Matches"
    ("Id", "TournamentId", "GroupId", "HomeTeamId", "VisitorTeamId",
     "Score_HomeTeamScore", "Score_VisitorTeamScore", "Score_HasExplicitResult",
     "Stage", "Round", "IsBye", "CompletedAt")
SELECT
    'db-index-fixture-match-' || lpad(tournament_no::text, 3, '0') || '-'
        || lpad(home_no::text, 2, '0') || '-' || lpad(visitor_no::text, 2, '0'),
    'db-index-fixture-tournament-' || lpad(tournament_no::text, 3, '0'),
    'db-index-fixture-group-' || lpad(tournament_no::text, 3, '0'),
    'db-index-fixture-team-' || lpad(tournament_no::text, 3, '0') || '-' || lpad(home_no::text, 2, '0'),
    'db-index-fixture-team-' || lpad(tournament_no::text, 3, '0') || '-' || lpad(visitor_no::text, 2, '0'),
    1,
    0,
    true,
    'GROUP',
    1,
    false,
    now() - make_interval(secs => home_no * 32 + visitor_no)
FROM generate_series(1, 100) AS gs(tournament_no)
CROSS JOIN generate_series(1, 32) AS hs(home_no)
CROSS JOIN LATERAL generate_series(home_no + 1, 32) AS away(visitor_no);

ANALYZE "Tournaments";
ANALYZE "Teams";
ANALYZE "Groups";
ANALYZE "GroupTeams";
ANALYZE "Matches";

COMMIT;
