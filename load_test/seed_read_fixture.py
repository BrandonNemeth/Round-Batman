"""Seed or remove a maximum-size, read-only Round-Batman tournament fixture.

The fixture stays within the domain limit: 32 teams and 496 round-robin matches.
It is intended for performance testing on a disposable database only.
"""

import argparse
import json
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from uuid import uuid4

DEFAULT_MANIFEST = Path("/tmp/round-batman-read-fixture.json")


def request_json(host, method, path, payload=None, expected_status=200):
    body = None if payload is None else json.dumps(payload).encode("utf-8")
    request = Request(
        f"{host.rstrip('/')}{path}",
        data=body,
        method=method,
        headers={"Content-Type": "application/json"},
    )
    try:
        with urlopen(request, timeout=120) as response:
            raw = response.read()
            if response.status != expected_status:
                raise RuntimeError(
                    f"{method} {path}: expected HTTP {expected_status}, "
                    f"got {response.status}"
                )
            return None if not raw else json.loads(raw)
    except HTTPError as error:
        detail = error.read().decode("utf-8", errors="replace")[:500]
        raise RuntimeError(
            f"{method} {path}: HTTP {error.code}: {detail}"
        ) from error
    except URLError as error:
        raise RuntimeError(f"{method} {path}: {error.reason}") from error


def remove_fixture(host, tournament_id, team_ids):
    if tournament_id:
        request_json(host, "DELETE", f"/tournaments/{tournament_id}", expected_status=204)
    for team_id in team_ids:
        request_json(host, "DELETE", f"/teams/{team_id}", expected_status=204)


def seed_fixture(host, manifest):
    if manifest.exists():
        raise RuntimeError(
            f"Manifest already exists: {manifest}. Clean it up or choose another path."
        )

    tag = uuid4().hex
    team_ids = []
    tournament_id = None
    try:
        for index in range(32):
            team = request_json(
                host,
                "POST",
                "/teams",
                {"name": f"perf-fixture-{tag}-team-{index:02d}"},
                expected_status=201,
            )
            team_ids.append(team["id"])

        tournament = request_json(
            host,
            "POST",
            "/tournaments",
            {
                "name": f"perf-fixture-{tag}-round-robin",
                "format": {
                    "type": "ROUND_ROBIN",
                    "numberOfGroups": 1,
                    "maxTeamsPerGroup": 32,
                },
            },
            expected_status=201,
        )
        tournament_id = tournament["id"]

        group = request_json(
            host,
            "POST",
            f"/tournaments/{tournament_id}/groups",
            {"name": f"perf-fixture-{tag}-group"},
            expected_status=201,
        )
        group_id = group["id"]

        request_json(
            host,
            "PATCH",
            f"/tournaments/{tournament_id}/groups/{group_id}/teams",
            {"teamIds": team_ids},
            expected_status=204,
        )
        matches = request_json(
            host,
            "POST",
            f"/tournaments/{tournament_id}/groups/{group_id}/generate-matches",
            expected_status=201,
        )
        if len(matches) != 496:
            raise RuntimeError(f"Expected 496 generated matches, got {len(matches)}")

        for index, match in enumerate(matches[:20]):
            request_json(
                host,
                "PATCH",
                f"/tournaments/{tournament_id}/matches/{match['id']}/score",
                {"homeTeamScore": 3 + index % 3, "visitorTeamScore": index % 2},
            )

        fixture = request_json(
            host, "GET", f"/tournaments/{tournament_id}", expected_status=200
        )
        teams = sum(len(item.get("teams", [])) for item in fixture["groups"])
        completed = sum(match.get("completedAt") is not None for match in fixture["matches"])
        if teams != 32 or len(fixture["matches"]) != 496 or completed != 20:
            raise RuntimeError(
                f"Fixture verification failed: teams={teams}, "
                f"matches={len(fixture['matches'])}, completed={completed}"
            )

        manifest.parent.mkdir(parents=True, exist_ok=True)
        manifest.write_text(
            json.dumps(
                {
                    "host": host.rstrip("/"),
                    "tournament_id": tournament_id,
                    "team_ids": team_ids,
                    "teams": teams,
                    "matches": len(matches),
                    "completed_matches": 20,
                },
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )
        print(
            f"Fixture ready: tournament_id={tournament_id}, "
            "teams=32, matches=496, completed_matches=20, status=IN_PROGRESS"
        )
        print(f"Manifest: {manifest}")
    except Exception:
        try:
            remove_fixture(host, tournament_id, team_ids)
        except Exception as cleanup_error:
            print(f"Fixture cleanup failed; inspect disposable DB: {cleanup_error}")
        raise


def cleanup_fixture(host, manifest):
    fixture = json.loads(manifest.read_text(encoding="utf-8"))
    tournament_id = fixture["tournament_id"]
    team_ids = fixture["team_ids"]
    remove_fixture(host, tournament_id, team_ids)
    manifest.unlink()
    print(f"Fixture removed: tournament_id={tournament_id}, teams={len(team_ids)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("seed", "cleanup"))
    parser.add_argument("--host", default="http://localhost:8080")
    parser.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST)
    args = parser.parse_args()

    if args.action == "seed":
        seed_fixture(args.host, args.manifest)
    else:
        cleanup_fixture(args.host, args.manifest)


if __name__ == "__main__":
    main()
