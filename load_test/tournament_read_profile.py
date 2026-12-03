"""Read-only Locust profile for a seeded 32-team, 496-match tournament.

Set ROUND_BATMAN_TOURNAMENT_ID to the fixture tournament ID before running.
The profile validates the full tournament and recent-match response shapes while
keeping request names stable for before/after comparisons.
"""

import os

from locust import HttpUser, between, task
from locust.exception import StopUser


class TournamentReadUser(HttpUser):
    wait_time = between(0.1, 0.2)

    def on_start(self):
        self.tournament_id = os.environ.get("ROUND_BATMAN_TOURNAMENT_ID")
        if not self.tournament_id:
            raise StopUser("Set ROUND_BATMAN_TOURNAMENT_ID to a seeded fixture.")

    def get_and_validate(self, path, name, validate):
        with self.client.get(path, name=name, catch_response=True) as response:
            if response.status_code != 200:
                response.failure(f"Expected HTTP 200, got {response.status_code}")
                return
            try:
                document = response.json()
                error = validate(document)
            except (ValueError, TypeError, KeyError) as exception:
                response.failure(f"Invalid JSON response: {exception}")
                return
            if error:
                response.failure(error)

    @task(3)
    def get_tournament(self):
        self.get_and_validate(
            f"/tournaments/{self.tournament_id}",
            "GET /tournaments/{tournamentId} (32-team fixture)",
            self.validate_tournament,
        )

    @task
    def get_all_tournaments(self):
        self.get_and_validate(
            "/tournaments",
            "GET /tournaments (32-team fixture)",
            self.validate_tournament_list,
        )

    @task
    def get_recent_matches(self):
        self.get_and_validate(
            f"/tournaments/{self.tournament_id}/matches/recent",
            "GET /tournaments/{tournamentId}/matches/recent (32-team fixture)",
            self.validate_recent_matches,
        )

    @staticmethod
    def validate_tournament(document):
        if not isinstance(document, dict):
            return "Expected a tournament object"
        groups = document.get("groups")
        matches = document.get("matches")
        if not isinstance(groups, list) or not isinstance(matches, list):
            return "Tournament response is missing groups or matches arrays"
        team_count = sum(
            len(group.get("teams", []))
            for group in groups
            if isinstance(group, dict)
        )
        if team_count != 32:
            return f"Expected 32 group-team memberships, got {team_count}"
        if len(matches) != 496:
            return f"Expected 496 matches, got {len(matches)}"
        return None

    def validate_tournament_list(self, document):
        if not isinstance(document, list):
            return "Expected a tournaments array"
        fixture = next(
            (item for item in document if isinstance(item, dict) and item.get("id") == self.tournament_id),
            None,
        )
        if fixture is None:
            return "Seeded tournament is missing from GET /tournaments"
        return self.validate_tournament(fixture)

    @staticmethod
    def validate_recent_matches(document):
        if not isinstance(document, list):
            return "Expected a recent matches array"
        if len(document) != 20:
            return f"Expected 20 recent matches, got {len(document)}"
        if any(not isinstance(match, dict) or not match.get("completedAt") for match in document):
            return "Recent match is missing completedAt"
        return None
