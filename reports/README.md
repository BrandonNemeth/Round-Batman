# Reportes y evidencia de rendimiento

Este directorio reúne el reporte, los datos crudos y las instrucciones para
reproducir las mediciones de Round-Batman. Está pensado para que las tablas y
cifras se puedan incorporar después a un documento LaTeX sin volver a abrir los
CSV de Locust.

## Contenido

| Ruta | Qué contiene |
| --- | --- |
| [`REPORTE_RENDIMIENTO.md`](REPORTE_RENDIMIENTO.md) | Reporte principal: baseline, optimizaciones, implementación, análisis multi-nodo y cobertura de criterios. |
| [`performance/medians.csv`](performance/medians.csv) | Una fila por configuración medida, con medianas, totales y número de corridas. Es la fuente recomendada para tablas resumen. |
| [`performance/summary.csv`](performance/summary.csv) | Una fila por corrida individual, con métricas HTTP y de ciclo. Sirve para mostrar dispersión o generar gráficas. |
| [`performance/summarize.py`](performance/summarize.py) | Reconstruye ambos CSV a partir de la evidencia cruda. No ejecuta carga ni modifica datos. |
| [`performance/evidence/baseline/`](performance/evidence/baseline/) | Tres corridas del baseline original en Compose. |
| [`performance/evidence/baseline-after-*/`](performance/evidence/) | Tres corridas por cada optimización de código en Compose. |
| [`performance/evidence/large-fixture-*/`](performance/evidence/) | Perfil de solo lectura sobre el fixture de 32 equipos y 496 partidos. |
| [`performance/evidence/index-fixture/`](performance/evidence/index-fixture/) | Planes `EXPLAIN (ANALYZE, BUFFERS)` del fixture de índices. |
| [`performance/evidence/multinode-kind/`](performance/evidence/multinode-kind/) | Evidencia del clúster kind, corridas históricas y README reproducible. |
| [`performance/evidence/multinode-kind/final/`](performance/evidence/multinode-kind/final/) | Corridas finales: referencia 5 usuarios, saturación 150 usuarios y escalamiento de lectura. |

Cada corrida de Locust conserva `stats`, `stats_history`, `failures` y
`exceptions`. Los archivos de `multinode-kind/final/prometheus/` son respuestas
instantáneas de la API de Prometheus al terminar cada carga: RPS y p95 por pod,
CPU y memoria por nodo, y CPU de PostgreSQL.

## Resultados clave

Mediana de tres corridas por configuración, salvo donde se indique. La carga de
referencia usa 5 usuarios, formato híbrido, 8 equipos y 2 minutos. Las pruebas de
saturación y de lectura se reportan aparte y no comparten metas con el baseline.

| Etapa | Configuración | HTTP req/s | HTTP p95 | Ciclo p95 | Fallos | Fuente |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| Baseline | Compose, 1 API | 131.29 | 6 ms | 220 ms | 0 / 47,190 | `baseline/` |
| Optimizaciones | Compose, 1 API | 138.28 | 5 ms | 130 ms | 0 / 49,301 | `baseline-after-batch/` |
| Multi-nodo | kind, 1 réplica (imagen final) | 134.91 | 6 ms | 140 ms | 0 / 47,577 | `multinode-kind/final/reference-5u-one-replica/` |
| Multi-nodo | kind, 2 réplicas (imagen final) | 134.64 | 6 ms | 150 ms | 0 / 48,052 | `multinode-kind/final/reference-5u-two-replicas/` |
| Lectura | kind, 1 réplica | 1,343.03 | 180 ms | — | 0 / 242,793 | `multinode-kind/final/read-scaling-one-replica/` |
| Lectura | kind, 2 réplicas | 1,592.34 | 110 ms | — | 0 / 288,738 | `multinode-kind/final/read-scaling-two-replicas/` |
| Escritura 150 u | kind, 1 réplica | 2,599.55 | 33 ms | 1,600 ms | 0 / 473,162 | `multinode-kind/final/saturation-150u-one-replica/` |
| Escritura 150 u | kind, 2 réplicas | 2,507.27 | 34 ms | 1,600 ms | 0 / 451,171 | `multinode-kind/final/saturation-150u-two-replicas/` |

La conclusión corta: las réplicas mejoran **+18.6 %** el throughput y reducen
**−38.9 %** el p95 en lectura, pero no mejoran el flujo de escritura porque el
cuello de botella es el PostgreSQL único. El detalle está en la sección 4 del
reporte y en el README de la evidencia.

## Reproducción

### Requisitos

- .NET 10 SDK, Podman y Podman Compose.
- Locust 2.47.0 en un entorno virtual fuera del repositorio.
- Para multi-nodo: `kind`, `kubectl` y Helm 3.
- Para métricas: `kube-prometheus-stack` (véase
  [`../kubernetes/monitoring/README.md`](../kubernetes/monitoring/README.md)).

```bash
python3 -m venv ~/.venvs/round-batman-load
~/.venvs/round-batman-load/bin/pip install -r load_test/requirements.txt
```

### 1. Baseline en Compose

El baseline se ejecutó con un volumen propio para no tocar otras bases. Antes de
empezar, confirme que el volumen es desechable y que las tablas están vacías.

```bash
cp .env.example .env          # defina POSTGRES_PASSWORD
podman compose up --build -d
curl --fail http://localhost:8080/health
curl --fail http://localhost:8080/health/db
```

Compruebe que no hay datos de negocio:

```bash
podman compose exec -T postgres psql -U roundbatman -d roundbatman -Atc '
SELECT
  (SELECT count(*) FROM "Teams") AS teams,
  (SELECT count(*) FROM "Tournaments") AS tournaments,
  (SELECT count(*) FROM "Groups") AS groups,
  (SELECT count(*) FROM "Matches") AS matches,
  (SELECT count(*) FROM "GroupTeams") AS memberships;'
```

Ejecute tres corridas de referencia:

```bash
for run in 1 2 3; do
  ~/.venvs/round-batman-load/bin/locust -f load_test/locustfile.py \
    --host http://localhost:8080 --tournament-type HYBRID \
    --headless --users 5 --spawn-rate 1 --run-time 2m \
    --stop-timeout 60 --teams-per-tournament 8 \
    --csv "/tmp/round-batman-baseline-${run}"
done
```

Repita la consulta de conteo después de cada corrida. Los escenarios incluyen
limpieza; si una corrida se interrumpe sin `--stop-timeout`, pueden quedar
registros y esa corrida debe descartarse. No borre tablas completas si el volumen
no es exclusivo del benchmark.

Para reproducir las comparaciones por optimización, use el mismo comando sobre
las imágenes de cada etapa y guarde los CSV en carpetas separadas. El detalle de
cada cambio está en la sección 3 del reporte.

### 2. Clúster multi-nodo en kind

La definición está en [`../kind-multinode.yml`](../kind-multinode.yml). Usa
1 control-plane y 2 workers, y publica la API en `127.0.0.1:8081` para no chocar
con Compose en `:8080`.

```bash
# Podman rootless requiere el scope con Delegate=yes.
KIND_EXPERIMENTAL_PROVIDER=podman \
  systemd-run --scope --user -p Delegate=yes -- \
  kind create cluster --config kind-multinode.yml

podman build -f Containerfile -t localhost/round-batman:dev .
podman save localhost/round-batman:dev -o /tmp/round-batman.tar
KIND_EXPERIMENTAL_PROVIDER=podman \
  kind load image-archive /tmp/round-batman.tar --name round-batman-multi

kubectl --context kind-round-batman-multi apply -f kubernetes/namespace.yml
kubectl --context kind-round-batman-multi apply -f database/postgres-secret.yml
kubectl --context kind-round-batman-multi apply -f kubernetes/app-config.yml
kubectl --context kind-round-batman-multi apply -f database/postgres.yml
kubectl --context kind-round-batman-multi apply -f kubernetes/api.yml
kubectl --context kind-round-batman-multi apply -f kubernetes/api-multinode-patch.yml
kubectl --context kind-round-batman-multi -n round-batman rollout status \
  deployment/round-batman-api --timeout=180s
```

`kubernetes/api.yml` fija `Maximum Pool Size=40` por réplica. No lo aumente sin
revisar `max_connections` de PostgreSQL: con dos réplicas, dos pools de 100
agotan las 100 conexiones del servidor y producen 503.

Para alternar réplicas:

```bash
kubectl --context kind-round-batman-multi -n round-batman scale \
  deployment/round-batman-api --replicas=1   # o 2
kubectl --context kind-round-batman-multi -n round-batman rollout status \
  deployment/round-batman-api --timeout=180s
```

Las corridas de referencia usan el mismo comando de Locust contra
`http://localhost:8081`. Las de saturación usan 150 usuarios, 60 segundos y
`--stop-timeout 120`.

### 3. Métricas y dashboard

El stack de monitoreo se instala con Helm; los valores están en
[`../kubernetes/monitoring/prometheus-values.yml`](../kubernetes/monitoring/prometheus-values.yml).
En el clúster multi-nodo no hay NodePort publicado para Grafana/Prometheus, así
que se usaron port-forwards:

```bash
kubectl --context kind-round-batman-multi -n monitoring \
  port-forward service/monitoring-grafana 3001:80
kubectl --context kind-round-batman-multi -n monitoring \
  port-forward service/monitoring-kube-prometheus-prometheus 9091:9090
```

Grafana queda en `http://localhost:3001` (`admin`/`admin`) y Prometheus en
`http://localhost:9091`. El dashboard **Round-Batman / API and database** incluye
RPS y p95 por pod, réplicas por nodo y CPU/memoria por nodo. Las consultas usadas
para los snapshots están en
[`performance/evidence/multinode-kind/README.md`](performance/evidence/multinode-kind/README.md).

### 4. Escalamiento de lectura

El perfil de lectura usa un torneo Round Robin de 32 equipos y 496 partidos. El
fixture se crea y se elimina por API; no requiere SQL manual.

```bash
python3 load_test/seed_read_fixture.py seed \
  --host http://localhost:8081 --manifest /tmp/read-fixture.json

TOURNAMENT_ID=$(python3 -c \
  'import json; print(json.load(open("/tmp/read-fixture.json"))["tournament_id"])')

ROUND_BATMAN_TOURNAMENT_ID="$TOURNAMENT_ID" \
  ~/.venvs/round-batman-load/bin/locust \
  -f load_test/tournament_read_profile.py --host http://localhost:8081 \
  --headless --users 400 --spawn-rate 20 --run-time 60s --stop-timeout 30 \
  --processes 4 --csv /tmp/round-batman-read

python3 load_test/seed_read_fixture.py cleanup \
  --host http://localhost:8081 --manifest /tmp/read-fixture.json
```

Use **4 procesos de Locust** para esta prueba. Con uno solo, la CPU del generador
limita la carga a ~830 req/s y aparece una advertencia de CPU alta que invalida
la comparación.

### 5. Regenerar las tablas

```bash
python3 reports/performance/summarize.py
```

El script lee `reports/performance/evidence/` y sobrescribe `summary.csv` y
`medians.csv`. Si agrega una carpeta de evidencia nueva, añada su metadata a
`EXPERIMENTS` en `summarize.py` para que aparezca en las tablas.

## Uso posterior en LaTeX

- Para una tabla resumen, use `performance/medians.csv`: ya tiene una fila por
  configuración y columnas estables.
- Para mostrar dispersión entre corridas, use `performance/summary.csv` y
  agrupe por `experiment`.
- Para gráficas de series temporales, use los `stats_history.csv` de cada
  corrida o exporte las series desde Prometheus.
- Los nombres y cifras del reporte se pueden citar directamente; las tablas de
  este README y del reporte salen de los mismos CSV.
- Si más adelante se agregan figuras LaTeX, conviene crearlas en un directorio
  `reports/latex/` y referenciar los CSV como fuente de verdad.

## Limpieza

```bash
# Compose: conserva el volumen salvo que se indique lo contrario.
podman compose down

# Clúster completo (borra también su almacenamiento local).
kind delete cluster --name round-batman-multi
```

Los fixtures de índice y de lectura solo deben ejecutarse contra una base
desechable. Sus scripts de limpieza son:

```bash
python3 load_test/seed_read_fixture.py cleanup \
  --host http://localhost:8080 --manifest /tmp/read-fixture.json

podman compose exec -T postgres psql -v ON_ERROR_STOP=1 \
  -U roundbatman -d roundbatman < load_test/cleanup_index_fixture.sql
```

## Limitaciones que deben acompañar a las cifras

- El baseline y las optimizaciones son locales y de baja escala; no son
  capacidad de producción.
- Los tres nodos de kind son contenedores sobre el mismo host físico. El reparto
  es lógico: no hay aislamiento real de CPU, red ni disco entre nodos.
- PostgreSQL comparte el worker2 con una réplica de la API en el clúster.
- La carga de referencia es cerrada y ligera; el throughput está limitado por el
  ritmo de los usuarios, no por la capacidad del servidor.
- Las pruebas de saturación y de lectura tienen condiciones y metas propias; no
  se deben mezclar con la tabla del baseline.
