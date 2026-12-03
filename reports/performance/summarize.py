#!/usr/bin/env python3
"""Rebuild the consolidated performance tables from the raw Locust CSV files.

The script only reads files under reports/performance/evidence and writes
summary.csv (one row per run) and medians.csv (one row per experiment and
configuration). It does not run load tests or modify the evidence.
"""

from __future__ import annotations

import csv
import statistics
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
EVIDENCE = REPO_ROOT / "reports" / "performance" / "evidence"

# Configuration metadata that the Locust CSV files do not contain.
EXPERIMENTS = [
    ("baseline-compose", "compose-1-api", 5, 0, 1, 120,
     EVIDENCE / "baseline", "Baseline original del reporte"),
    ("split-query-compose", "compose-1-api", 5, 0, 1, 120,
     EVIDENCE / "baseline-after-split", "Optimización 1"),
    ("team-query-compose", "compose-1-api", 5, 0, 1, 120,
     EVIDENCE / "baseline-after-team-query", "Optimización 2"),
    ("batch-simulation-compose", "compose-1-api", 5, 0, 1, 120,
     EVIDENCE / "baseline-after-batch", "Optimización 3; baseline final de Compose"),
    ("fixture32-before", "compose-1-api", 5, 0, 1, 30,
     EVIDENCE / "large-fixture-before", "Fixture de 32 equipos antes de optimizar"),
    ("fixture32-split-query", "compose-1-api", 5, 0, 1, 30,
     EVIDENCE / "large-fixture-after", "Fixture de 32 equipos con AsSplitQuery"),
    ("fixture32-team-query", "compose-1-api", 5, 0, 1, 30,
     EVIDENCE / "large-fixture-after-team-query", "Fixture de 32 equipos con consulta acotada"),
    ("multinode-reference-1rep", "kind-1-replica", 5, 1, 1, 120,
     EVIDENCE / "multinode-kind" / "final" / "reference-5u-one-replica", "Carga de referencia en kind"),
    ("multinode-reference-2rep", "kind-2-replicas", 5, 2, 1, 120,
     EVIDENCE / "multinode-kind" / "final" / "reference-5u-two-replicas", "Carga de referencia en kind"),
    ("multinode-saturation-40u-1rep", "kind-1-replica", 40, 1, 1, 60,
     EVIDENCE / "multinode-kind" / "saturation-40u-one-replica", "Exploratoria previa a la corrección de nombres"),
    ("multinode-saturation-40u-2rep", "kind-2-replicas", 40, 2, 1, 60,
     EVIDENCE / "multinode-kind" / "saturation-40u-two-replicas", "Exploratoria previa a la corrección de nombres"),
    ("multinode-saturation-150u-1rep-prefix", "kind-1-replica", 150, 1, 1, 60,
     EVIDENCE / "multinode-kind" / "saturation-150u-one-replica", "Previa a la corrección de la carrera de nombres"),
    ("multinode-saturation-150u-2rep-pool-before", "kind-2-replicas", 150, 2, 1, 60,
     EVIDENCE / "multinode-kind" / "saturation-150u-two-replicas-before-pool-fix", "Pool de conexiones sin límite; 503"),
    ("multinode-saturation-150u-2rep-pool-after", "kind-2-replicas", 150, 2, 1, 60,
     EVIDENCE / "multinode-kind" / "saturation-150u-two-replicas-after-pool-fix", "Pool corregido; aún con la carrera de nombres"),
    ("multinode-saturation-150u-1rep-final", "kind-1-replica", 150, 1, 1, 60,
     EVIDENCE / "multinode-kind" / "final" / "saturation-150u-one-replica", "Imagen final"),
    ("multinode-saturation-150u-2rep-final", "kind-2-replicas", 150, 2, 1, 60,
     EVIDENCE / "multinode-kind" / "final" / "saturation-150u-two-replicas", "Imagen final"),
    ("multinode-read-scaling-1rep", "kind-1-replica", 400, 1, 4, 60,
     EVIDENCE / "multinode-kind" / "final" / "read-scaling-one-replica", "Perfil de solo lectura; 4 procesos Locust"),
    ("multinode-read-scaling-2rep", "kind-2-replicas", 400, 2, 4, 60,
     EVIDENCE / "multinode-kind" / "final" / "read-scaling-two-replicas", "Perfil de solo lectura; 4 procesos Locust"),
]

RUN_FIELDS = [
    "experiment",
    "configuration",
    "run",
    "users",
    "api_replicas",
    "locust_processes",
    "duration_s",
    "http_requests",
    "http_failures",
    "http_rps",
    "http_p95_ms",
    "http_avg_ms",
    "cycle_samples",
    "cycle_failures",
    "cycle_avg_ms",
    "cycle_p95_ms",
    "evidence_file",
    "notes",
]

MEDIAN_FIELDS = [
    "experiment",
    "configuration",
    "runs",
    "users",
    "api_replicas",
    "locust_processes",
    "duration_s",
    "http_requests",
    "http_failures",
    "http_rps_median",
    "http_rps_min",
    "http_rps_max",
    "http_p95_ms_median",
    "http_avg_ms_median",
    "cycle_avg_ms_median",
    "cycle_p95_ms_median",
    "notes",
]


def aggregate_row(stats_file: Path) -> dict[str, str]:
    with stats_file.open(newline="", encoding="utf-8") as handle:
        rows = list(csv.DictReader(handle))
    http = next(row for row in rows if row["Name"] == "Aggregated")
    cycle = next((row for row in rows if row["Type"] == "SCENARIO"), None)
    return {"http": http, "cycle": cycle or {}}


def build() -> tuple[list[dict[str, object]], list[dict[str, object]]]:
    run_rows: list[dict[str, object]] = []
    median_rows: list[dict[str, object]] = []

    for experiment, configuration, users, replicas, processes, duration, folder, notes in EXPERIMENTS:
        stats_files = sorted(folder.glob("*_stats.csv"))
        if not stats_files:
            raise FileNotFoundError(f"No stats files found in {folder}")

        experiment_runs: list[dict[str, object]] = []
        for index, stats_file in enumerate(stats_files, start=1):
            row = aggregate_row(stats_file)
            http, cycle = row["http"], row["cycle"]
            record: dict[str, object] = {
                "experiment": experiment,
                "configuration": configuration,
                "run": index,
                "users": users,
                "api_replicas": replicas or "",
                "locust_processes": processes,
                "duration_s": duration,
                "http_requests": int(http["Request Count"]),
                "http_failures": int(http["Failure Count"]),
                "http_rps": round(float(http["Requests/s"]), 2),
                "http_p95_ms": float(http["95%"]),
                "http_avg_ms": round(float(http["Average Response Time"]), 2),
                "cycle_samples": int(cycle.get("Request Count", 0)),
                "cycle_failures": int(cycle.get("Failure Count", 0)),
                "cycle_avg_ms": round(float(cycle["Average Response Time"]), 2) if cycle else "",
                "cycle_p95_ms": float(cycle["95%"]) if cycle else "",
                "evidence_file": str(stats_file.relative_to(REPO_ROOT)),
                "notes": notes,
            }
            run_rows.append(record)
            experiment_runs.append(record)

        with_cycle = [row for row in experiment_runs if row["cycle_avg_ms"] != ""]

        median_rows.append(
            {
                "experiment": experiment,
                "configuration": configuration,
                "runs": len(experiment_runs),
                "users": users,
                "api_replicas": replicas or "",
                "locust_processes": processes,
                "duration_s": duration,
                "http_requests": sum(int(row["http_requests"]) for row in experiment_runs),
                "http_failures": sum(int(row["http_failures"]) for row in experiment_runs),
                "http_rps_median": round(statistics.median(float(row["http_rps"]) for row in experiment_runs), 2),
                "http_rps_min": min(float(row["http_rps"]) for row in experiment_runs),
                "http_rps_max": max(float(row["http_rps"]) for row in experiment_runs),
                "http_p95_ms_median": statistics.median(float(row["http_p95_ms"]) for row in experiment_runs),
                "http_avg_ms_median": round(statistics.median(float(row["http_avg_ms"]) for row in experiment_runs), 2),
                "cycle_avg_ms_median": statistics.median(float(row["cycle_avg_ms"]) for row in with_cycle) if with_cycle else "",
                "cycle_p95_ms_median": statistics.median(float(row["cycle_p95_ms"]) for row in with_cycle) if with_cycle else "",
                "notes": notes,
            }
        )

    return run_rows, median_rows


def write_csv(path: Path, fields: list[str], rows: list[dict[str, object]]) -> None:
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def main() -> None:
    run_rows, median_rows = build()
    output_dir = Path(__file__).resolve().parent
    write_csv(output_dir / "summary.csv", RUN_FIELDS, run_rows)
    write_csv(output_dir / "medians.csv", MEDIAN_FIELDS, median_rows)
    print(f"summary.csv: {len(run_rows)} runs")
    print(f"medians.csv: {len(median_rows)} configurations")


if __name__ == "__main__":
    main()
