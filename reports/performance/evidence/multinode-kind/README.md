# Evidencia de rendimiento multinodo (kind)

Mediciones del 2026-12-02 con revalidación final del 2026-12-03 sobre un
clúster local de Kubernetes creado con kind.
Esta evidencia complementa la sección 4 de
[`../../../REPORTE_RENDIMIENTO.md`](../../../REPORTE_RENDIMIENTO.md). No sustituye al
baseline de Compose: son topologías y condiciones distintas.

## Topología

| Elemento | Configuración |
| --- | --- |
| Clúster | `round-batman-multi`, Kubernetes v1.37.0, kind v0.33.0 sobre Podman rootless |
| Nodos | 1 control-plane + 2 workers (`round-batman-multi-worker`, `-worker2`) |
| API | `localhost/round-batman:dev`, 2 réplicas con anti-afinidad preferida y `topologySpreadConstraints`; una por worker |
| PostgreSQL | 1 réplica (`round-batman-db-0`) con PVC, programada en `round-batman-multi-worker2` |
| Observabilidad | kube-prometheus-stack en el namespace `monitoring`; ServiceMonitor de la API y dashboard `round-batman` |
| Entrada | NodePort 30080 del clúster mapeado a `127.0.0.1:8081` |
| Generador | Locust 2.47.0 en el host, contra `http://localhost:8081` |

Los tres nodos de kind son contenedores en el mismo host físico (Ryzen 9 9900X,
24 CPU lógicas, 60 GiB). El reparto es lógico: no hay aislamiento de CPU, red ni
disco entre nodos. Las conclusiones se limitan a esa condición.

## Reproducción

```bash
# 1. Clúster (Podman rootless requiere el scope con Delegate=yes)
KIND_EXPERIMENTAL_PROVIDER=podman \
  systemd-run --scope --user -p Delegate=yes -- \
  kind create cluster --config kind-multinode.yml

# 2. Imagen local
podman build -f Containerfile -t localhost/round-batman:dev .
podman save localhost/round-batman:dev -o /tmp/round-batman.tar
KIND_EXPERIMENTAL_PROVIDER=podman \
  kind load image-archive /tmp/round-batman.tar --name round-batman-multi

# 3. Aplicación, base de datos y dos réplicas
kubectl --context kind-round-batman-multi apply -f kubernetes/namespace.yml
kubectl --context kind-round-batman-multi apply -f database/postgres-secret.yml
kubectl --context kind-round-batman-multi apply -f kubernetes/app-config.yml
kubectl --context kind-round-batman-multi apply -f database/postgres.yml
kubectl --context kind-round-batman-multi apply -f kubernetes/api.yml
kubectl --context kind-round-batman-multi apply -f kubernetes/api-multinode-patch.yml
kubectl --context kind-round-batman-multi -n round-batman rollout status \
  deployment/round-batman-api --timeout=180s

# 4. Observabilidad (necesaria para las métricas por pod/nodo)
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
  --version 92.18.0 --kube-context kind-round-batman-multi \
  --namespace monitoring --create-namespace --wait --timeout 15m \
  -f kubernetes/monitoring/prometheus-values.yml
kubectl --context kind-round-batman-multi apply \
  -f kubernetes/monitoring/api-servicemonitor.yml \
  -f kubernetes/monitoring/round-batman-dashboard.yml

# 5. Carga de referencia (misma que el baseline de Compose)
~/.venvs/round-batman-load/bin/locust -f load_test/locustfile.py \
  --host http://localhost:8081 --tournament-type HYBRID \
  --headless --users 5 --spawn-rate 1 --run-time 2m \
  --stop-timeout 60 --teams-per-tournament 8 \
  --csv /tmp/round-batman-kind

# 6. Escalamiento de lectura: fixture de 32 equipos y 496 partidos
python3 load_test/seed_read_fixture.py seed \
  --host http://localhost:8081 --manifest /tmp/read-fixture.json
TOURNAMENT_ID=$(python3 -c \
  'import json; print(json.load(open("/tmp/read-fixture.json"))["tournament_id"])')
ROUND_BATMAN_TOURNAMENT_ID="$TOURNAMENT_ID" \
  ~/.venvs/round-batman-load/bin/locust \
  -f load_test/tournament_read_profile.py \
  --host http://localhost:8081 --headless --users 400 --spawn-rate 20 \
  --run-time 60s --stop-timeout 30 --processes 4 \
  --csv /tmp/round-batman-read
python3 load_test/seed_read_fixture.py cleanup \
  --host http://localhost:8081 --manifest /tmp/read-fixture.json
```

Para variar las réplicas se usó
`kubectl --context kind-round-batman-multi -n round-batman scale deployment/round-batman-api --replicas=N`.
Para la prueba de lectura se usaron **4 procesos de Locust**; con uno solo, la
CPU del generador limitaba la prueba a ~830 req/s y emitía una advertencia.

## Inventario de corridas

Las corridas finales, con la imagen que incluye la corrección de la carrera de
nombres, están en `final/`:

| Carpeta | Usuarios | Duración | Réplicas | Corridas | Objetivo |
| --- | ---: | ---: | ---: | ---: | --- |
| `final/reference-5u-one-replica/` | 5 | 2 min | 1 | 3 | Referencia comparable al baseline |
| `final/reference-5u-two-replicas/` | 5 | 2 min | 2 | 3 | Referencia comparable al baseline |
| `final/saturation-150u-one-replica/` | 150 | 1 min | 1 | 3 | Saturación de escritura con una réplica |
| `final/saturation-150u-two-replicas/` | 150 | 1 min | 2 | 3 | Saturación de escritura con dos réplicas |
| `final/read-scaling-one-replica/` | 400 | 1 min | 1 | 3 | Escalamiento de lectura |
| `final/read-scaling-two-replicas/` | 400 | 1 min | 2 | 3 | Escalamiento de lectura |

Las carpetas de la raíz conservan las corridas históricas: referencia con una y
dos réplicas, saturación de 40 usuarios y las tandas de 150 usuarios antes y
después de limitar el pool de conexiones. Sirven para explicar el hallazgo de
`max_connections`, no para las tablas finales.

Cada corrida conserva `stats`, `stats_history`, `failures` y `exceptions` de
Locust. Los archivos `prometheus/*.json` son respuestas instantáneas de la API
de Prometheus al terminar la carga: RPS por pod, p95 por pod, CPU y memoria por
nodo, y CPU de PostgreSQL.

Consultas usadas:

```promql
# RPS por pod
sum by (pod) (rate(http_server_request_duration_seconds_count{namespace="round-batman",pod=~"round-batman-api.*"}[1m]))

# p95 por pod
histogram_quantile(0.95, sum by (le, pod) (rate(http_server_request_duration_seconds_bucket{namespace="round-batman",pod=~"round-batman-api.*"}[2m])))

# CPU de la API por nodo (núcleos)
sum by (node) (
  rate(container_cpu_usage_seconds_total{namespace="round-batman",pod=~"round-batman-api.*",container!="",image!=""}[1m])
  * on(namespace,pod) group_left(node)
  kube_pod_info{namespace="round-batman",pod=~"round-batman-api.*"}
)

# Réplicas por nodo
count by (node) (kube_pod_info{namespace="round-batman",pod=~"round-batman-api.*"})

# CPU de PostgreSQL
sum(rate(container_cpu_usage_seconds_total{namespace="round-batman",pod=~"round-batman-db.*",container!="",image!=""}[1m]))
```

## Hallazgos operativos

1. **Agotamiento de conexiones al escalar la API.** Cada proceso Npgsql abrió
   hasta 100 conexiones por defecto; con 2 réplicas se superó
   `max_connections=100` (97 utilizables) y PostgreSQL registró
   `FATAL: sorry, too many clients already`, con respuestas 503 en
   `GET /health/db`. Se corrigió fijando `Maximum Pool Size=40` por réplica en
   `kubernetes/api.yml`; los picos observados quedaron en 69–74 conexiones y
   desaparecieron los 503 y los FATAL. La regla es
   `réplicas × tamaño de pool < ~97` (con 3 réplicas haría falta 30 o un
   pooler externo como PgBouncer).
2. **Carrera en `POST /teams/generate`.** Dos peticiones concurrentes leían los
   nombres existentes antes de insertar y podían elegir el mismo nombre; el
   índice único `IX_Teams_Name` rechazaba la segunda y la API devolvía 500. Se
   confirmó en el log de PostgreSQL y se corrigió con un reintento ante `23505`
   (hasta ocho nombres nuevos por equipo), una excepción de dominio y una
   respuesta 409 para duplicados explícitos. La revalidación de 150 usuarios
   terminó con 0 fallos sobre 451,171 solicitudes.
3. **Reparto de tráfico y keep-alive.** El balanceo de kube-proxy es por
   conexión, no por petición. Con 5 usuarios el reparto observado fue 67/33;
   con 150 usuarios se acercó a 53/47. Ambas réplicas sirvieron tráfico y
   aparecieron como targets `up` en Prometheus.
4. **Escalamiento según el tipo de carga.** En lectura, 2 réplicas dieron
   **+18.6 %** de throughput y **−38.9 %** de p95 frente a 1 réplica. En el flujo de
   escritura, 2 réplicas no superaron a 1 porque PostgreSQL es el recurso
   compartido y las escrituras se serializan.
