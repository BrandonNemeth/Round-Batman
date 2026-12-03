# Reporte de rendimiento — Proyecto Final Round-Batman

**Curso:** Cómputo en la Nube (TIJ2602-ICC011-C7)  
**Estado:** baseline, optimizaciones, corrección de concurrencia y análisis multi-nodo medidos  
**Fecha del baseline:** 2026-12-02

> Este reporte se irá completando por etapas. Los resultados aquí presentados son mediciones reales de carga, no estimaciones. El baseline es local y de baja escala; no debe interpretarse como capacidad de producción.

## 1. Baseline de prueba

### Objetivo y alcance

Medir el comportamiento actual de la API y PostgreSQL antes de introducir nuevos cambios de rendimiento. Cada usuario simulado ejecuta un ciclo completo de torneo híbrido y elimina los recursos creados al terminar.

### Entorno registrado

| Elemento | Configuración |
| --- | --- |
| Commit medido | `bb884c5` (`feature/Kubertnets`) |
| Host | AMD Ryzen 9 9900X, 24 CPU lógicas, 60 GiB RAM |
| SO / kernel | Linux, `7.3.6-2-cachyos` |
| Contenedores | Podman 6.2.1, Podman Compose 1.6.0 |
| API | Imagen local, publicación Release con .NET SDK 10.0.404; runtime .NET 10.0.15 |
| Base de datos | PostgreSQL 16.15 en contenedor |
| Generador | Locust 2.47.0, Python 3.14.10 |
| Topología | Un contenedor API y un contenedor PostgreSQL en el mismo host; Locust también corrió en ese host |
| Volumen de datos inicial | 0 equipos, 0 torneos, 0 grupos y 0 partidos; migraciones aplicadas |

### Condiciones de carga

- Formato `HYBRID`; **5 usuarios**, con llegada de **1 usuario/segundo**.
- Duración de carga: **2 minutos** por ejecución.
- Cada torneo tiene **8 equipos**; el generador crea los recursos y los limpia al terminar.
- Cada usuario espera entre **1 y 3 segundos** entre ciclos completos.
- Se hicieron **3 ejecuciones válidas** con las mismas condiciones.
- Se estableció `--stop-timeout 60` para que Locust permita terminar el ciclo activo y ejecutar la limpieza al cerrar la prueba.
- El proceso API, PostgreSQL y sus cachés permanecieron activos entre ejecuciones. Se trata de mediciones en estado caliente; no se vaciaron cachés del sistema ni de PostgreSQL.
- Se comprobó que las tablas de negocio estaban vacías antes y después de cada ejecución válida.

Comando reproducible desde la raíz del repositorio:

```bash
~/.venvs/round-batman-load/bin/locust -f load_test/locustfile.py \
  --host http://localhost:8080 --tournament-type HYBRID \
  --headless --users 5 --spawn-rate 1 --run-time 2m \
  --stop-timeout 60 --teams-per-tournament 8 \
  --csv /tmp/round-batman-baseline \
  --html /tmp/round-batman-baseline.html
```

### Resultados

La latencia HTTP p95 corresponde a las solicitudes de API agregadas. La latencia p95 del ciclo es una medición sintética de Locust que abarca el flujo completo de torneo; ambas métricas son distintas y se reportan por separado.

| Ejecución | Solicitudes HTTP | Fallos | HTTP req/s | HTTP p95 | Ciclos completos | Ciclo promedio | Ciclo p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 15,544 | 0 (0 %) | 130.58 | 6 ms | 268 | 196.8 ms | 220 ms |
| 2 | 15,638 | 0 (0 %) | 131.29 | 6 ms | 269 | 194.3 ms | 220 ms |
| 3 | 16,008 | 0 (0 %) | 135.03 | 6 ms | 276 | 220.0 ms | 300 ms |
| **Mediana** | **15,638** | **0 (0 %)** | **131.29** | **6 ms** | **269** | **196.8 ms** | **220 ms** |

### Lectura del baseline

- No hubo fallos HTTP ni fallos de ciclo en las tres ejecuciones válidas.
- La mediana de throughput fue **131.29 solicitudes HTTP/s**.
- La mediana de p95 del ciclo completo fue **220 ms**; el p95 de solicitudes HTTP agregadas fue **6 ms**.
- El p95 del ciclo varió entre 220 y 300 ms; conservaremos la variación por ejecución para no ocultar dispersión con un único promedio.
- Esta carga parte de una BD vacía y mantiene pocos registros simultáneos. Sirve como referencia reproducible de carga ligera, pero todavía no permite concluir cuánto mejoran consultas con un volumen grande de datos.
- La carga se generó en el mismo host que API y BD, por lo que estos números no representan un cliente remoto ni un clúster distribuido.
- No se capturó CPU/memoria como serie temporal durante estas ejecuciones. Esa instrumentación queda para la etapa de análisis de recursos y nodos.

### Metas provisionales para comparar cambios

Estas metas se proponen para la **misma carga y topología** del baseline; deben revisarse cuando acordemos un volumen de datos representativo:

- Tasa de fallos **≤ 1 %**.
- Throughput **≥ 124.7 solicitudes/s**, equivalente al 95 % de la mediana actual.
- p95 del ciclo completo **≤ 187 ms**, objetivo de mejora del 15 % respecto a la mediana actual de 220 ms.

No se presentan como SLO de producción. Si cambia el número de usuarios, el tamaño inicial de la BD o la topología, debe generarse otro baseline comparable antes de juzgar la optimización.

### Evidencia cruda

Los CSV de Locust para cada ejecución —estadísticas finales, historial, fallos y excepciones— están guardados en [`performance/evidence/baseline/`](performance/evidence/baseline/). El HTML de cada corrida se generó fuera del repositorio; los CSV conservan las métricas utilizadas en las tablas anteriores.

### Nota de reproducibilidad y limpieza

Una corrida exploratoria inicial usó el cierre inmediato predeterminado de Locust y dejó 6 equipos de un escenario interrumpido. Se descartó esa corrida, se borraron únicamente esos registros del volumen temporal de baseline y se repitieron las mediciones con `--stop-timeout 60`. Las tres corridas incluidas arriba terminaron sin fallos y con las cuatro tablas de negocio en cero.

## 2. Identificación de optimizaciones

El análisis estático identificó los siguientes candidatos. Las dos optimizaciones de código se implementaron y compararon; los candidatos de índices se evaluaron con planes y no se añadieron cambios de esquema sin una mejora demostrada:

| Candidato | Tipo | Evidencia actual | Justificación / verificación |
| --- | --- | --- | --- |
| Separar la carga de colecciones de torneo | Código/EF Core | `PostgresTournamentRepository.Query()` incluye `Groups -> Teams` y también `Matches` en una sola consulta. | Dos colecciones relacionadas pueden multiplicar filas del JOIN y repetir los datos de partidos por cada equipo. Evaluar `AsSplitQuery()` y comparar latencia, filas/bytes y uso de recursos para un torneo de 32 equipos. |
| Evitar cargar el torneo completo para obtener nombres de equipos | Código/consulta | `MatchRoutes.BuildTeamsByIdAsync()` llama `GetByIdAsync()`, cuya consulta también carga todos los grupos, equipos y partidos. Se usa al formar DTOs de varios endpoints de partidos. | Una búsqueda de nombres puede leer muchas filas que no necesita. Comparar con una consulta acotada a grupos/equipos y medir, sobre todo, `/matches/recent` y `/matches/{matchId}` en un torneo grande. |
| Evaluar índice para ordenamiento de torneos | BD | `PostgresTournamentRepository.GetAllAsync()` ordena por `Tournament.Name`; el modelo no declara un índice para ese ordenamiento. | Revisar `EXPLAIN (ANALYZE, BUFFERS)` de `GET /tournaments` con varios torneos antes de agregar un B-tree en `Tournaments.Name`; el JOIN de colecciones también puede dominar el costo. |
| Verificar el índice del historial reciente | BD | `GetRecentCompletedAsync()` filtra por torneo y `CompletedAt`, ordena por `CompletedAt DESC, Id` y limita a 20. Existe el índice `(TournamentId, CompletedAt)`. | Con 496 filas el plan eligió scan secuencial (0.122 ms); con 49,600 filas usó el índice existente. No se justifica añadir otro índice a esta consulta en las pruebas actuales. |

### Índices BD existentes y su función

Los índices siguientes están declarados en `RoundBatmanDbContext` y se verificaron en PostgreSQL. Son parte de las optimizaciones de BD ya implementadas en el proyecto; no se añadieron duplicados durante esta etapa.

| Índice | Consulta / beneficio esperado |
| --- | --- |
| `Teams(Name)` único | Apoya `GET /teams` ordenado por nombre y evita nombres duplicados. |
| `Groups(TournamentId, Name)` único | Filtra grupos por torneo y garantiza que los nombres de grupo sean únicos dentro del torneo. |
| `Matches(TournamentId, GroupId)` | Apoya la consulta de partidos por grupo/torneo. |
| `Matches(TournamentId, Stage, Round)` | Apoya la lectura de partidos de una fase y ronda durante la progresión del torneo. |
| `Matches(TournamentId, CompletedAt)` | Apoya el filtro por torneo y la selección de partidos completados recientes. En el fixture pequeño hubo scan secuencial; con 49,600 partidos se verificó un `Index Scan Backward`. |
| `GroupTeams(GroupId, TeamsId)` (PK) y `GroupTeams(TeamsId)` | Apoyan las búsquedas de membresía en ambas direcciones de la relación muchos-a-muchos. |
| `Matches(HomeTeamId)` y `Matches(VisitorTeamId)` | Respaldan las referencias/relaciones de partidos con equipos. |

### Verificación de índices con volumen mayor

Para que PostgreSQL tuviera una muestra selectiva, se usó un fixture transitorio con 100 torneos Round Robin válidos: **3,200 equipos, 100 grupos y 49,600 partidos completados**. Los planes se capturaron con `EXPLAIN (ANALYZE, BUFFERS)` y se guardaron en `performance/evidence/index-fixture/`.

| Consulta | Plan observado | Tiempo SQL |
| --- | --- | ---: |
| Recientes del torneo 001, `LIMIT 20` | `Index Scan Backward` en `IX_Matches_TournamentId_CompletedAt` + sort incremental | 0.081 ms |
| Misma consulta con scans por índice desactivados en esa sesión | Sequential scan de 49,600 filas + top-N sort | 4.803 ms |
| Partidos por torneo/grupo | `Index Scan` en `IX_Matches_TournamentId_GroupId` | 0.086 ms |
| Partidos por torneo/fase/ronda | `Index Scan` en `IX_Matches_TournamentId_Stage_Round` | 0.071 ms |
| Torneos ordenados por nombre (100 filas) | Sequential scan + sort | 0.047 ms |

El contraste del historial equivale a aproximadamente **98.3 % menos tiempo SQL** para el plan indexado en esta muestra caliente. La comparación secuencial fue solo diagnóstica, al desactivar temporalmente los index scans para esa conexión; no se modificó el esquema. No añadí un índice duplicado para `CompletedAt`, y 100 torneos no justificaron introducir un índice de nombre. El fixture es reproducible con `load_test/seed_index_fixture.sql`, los planes con `load_test/index_query_plans.sql` y se elimina con `load_test/cleanup_index_fixture.sql`.

Para validar las hipótesis preparé un fixture reproducible de lectura: un torneo Round Robin con el máximo permitido de **32 equipos y 496 partidos**, de los cuales 20 tienen resultado para ejercitar el historial reciente. El fixture se creó y verificó por API, permaneció durante las comparaciones y se limpió al terminar. Esta prueba focalizada se reporta aparte del baseline estándar de 8 equipos; no mezclé sus resultados ni sus metas.

Antes de cambiar código, ejecuté tres corridas de 30 segundos, 5 usuarios y una espera de 0.1–0.2 s entre lecturas. El perfil de solo lectura cubrió `GET /tournaments`, `GET /tournaments/{id}` y `GET /matches/recent`; las tres corridas tuvieron cero errores.

| Endpoint del fixture | p95 por corrida | Mediana p95 | Promedio mediano |
| --- | --- | ---: | ---: |
| `GET /tournaments` | 68 / 64 / 66 ms | 66 ms | 60.7 ms |
| `GET /tournaments/{id}` | 62 / 59 / 59 ms | 59 ms | 54.0 ms |
| `GET /matches/recent` | 61 / 58 / 60 ms | 60 ms | 54.1 ms |

Un `EXPLAIN (ANALYZE, BUFFERS)` de la forma equivalente del JOIN de las colecciones del torneo devolvió **15,872 filas reales** (estimación: 496); el plan hizo 32 lecturas de los 496 partidos y un sort external-merge que usó aproximadamente **3,880 kB temporales**. La ejecución SQL tardó 32.478 ms. El plan de historial reciente leyó 496 filas y ordenó 20 en 0.122 ms mediante scan secuencial; ese volumen es demasiado pequeño para justificar cambiar el índice actual. Los planes se guardaron en `performance/evidence/large-fixture-before/`.

El SQL usado para `EXPLAIN` representa la forma de los `Include` configurados; no se presenta como captura literal de `ToQueryString()` de EF Core. Las dos hipótesis de consulta se implementaron y compararon con el mismo fixture y host (ver sección 3). En la muestra grande se confirmó el uso y beneficio del índice existente para recientes, por lo que no se agregó otro índice redundante. El análisis de índice para el ordenamiento de torneos queda pendiente de una muestra con más torneos.

## 3. Implementación y comparación

### Optimización 1: carga dividida de las colecciones del torneo

**Cambio aplicado:** se agregó `AsSplitQuery()` a la consulta base de `PostgresTournamentRepository`. No modifica el esquema ni requiere migración. Evita combinar en un solo JOIN la colección de equipos por grupo y la colección de partidos.

**Perfil focalizado de 32 equipos (3 corridas por versión, mismo fixture y 5 usuarios):**

| Endpoint | p95 mediano antes | p95 mediano después | Cambio |
| --- | ---: | ---: | ---: |
| `GET /tournaments` | 66 ms | 5 ms | −92.4 % |
| `GET /tournaments/{id}` | 59 ms | 6 ms | −89.8 % |
| `GET /matches/recent` | 60 ms | 7 ms | −88.3 % |

No se registraron errores. La BD conservó el fixture exacto durante las corridas; las tablas contenían 32 equipos, 1 torneo, 1 grupo, 496 partidos y 20 partidos completados. CSV antes/después: `performance/evidence/large-fixture-before/` y `performance/evidence/large-fixture-after/`.

**Repetición del baseline estándar de 8 equipos:**

| Métrica | Antes | Después de `AsSplitQuery()` | Meta provisional | Estado |
| --- | ---: | ---: | ---: | --- |
| Throughput HTTP mediano | 131.29 req/s | 133.62 req/s | ≥ 124.7 req/s | Cumple |
| HTTP p95 agregado mediano | 6 ms | 5 ms | — | Mejora |
| p95 mediano del ciclo | 220 ms | 210 ms | ≤ 187 ms | **Aún no cumple** |
| Errores HTTP | 0 / 47,190 | 2 / 47,570 (0.0042 %) | ≤ 1 % | Cumple |

Hubo un HTTP 500 en `POST /teams/generate` durante la primera corrida posterior al cambio; las otras dos corridas no tuvieron errores. Se conserva el registro y no se atribuye una causa sin evidencia concluyente. Esta tasa está por debajo de la meta provisional, pero el p95 del ciclo sigue 23 ms por encima del objetivo; se continuará con la segunda optimización candidata.

La suite `dotnet test RoundBatman.slnx` pasó para Domain (17), Repositories (22) y Delegates (29). El proyecto `RoundBatman.Api.Tests` no descubrió pruebas y el build emitió advertencias de conflicto entre versiones de `Microsoft.EntityFrameworkCore.Relational` 10.0.4 y 10.0.12; queda como pendiente de calidad del proyecto.

CSV del baseline estándar posterior al cambio: `performance/evidence/baseline-after-split/`.

### Optimización 2: obtener solo grupos y equipos al formar DTOs de partidos

**Cambio aplicado:** `MatchRoutes.BuildTeamsByIdAsync()` consulta ahora los grupos/equipos, en lugar de cargar el torneo con todos sus partidos. `PostgresGroupRepository.GetAllAsync()` usa `AsNoTracking()` porque esa ruta solo lee y transforma datos.

En el fixture de 32 equipos, `GET /matches/recent` bajó de p95 mediano **7 ms a 3 ms** (−57 %); las rutas de torneo se mantuvieron en 4–6 ms. En el flujo estándar de 8 equipos, tres corridas dieron throughput mediano **130.97 req/s**, p95 HTTP **5 ms**, p95 del ciclo **200 ms** y **0 fallos**. El throughput y la tasa de error cumplen sus metas; el p95 del ciclo sigue por encima de 187 ms. Evidencia: `performance/evidence/large-fixture-after-team-query/` y `performance/evidence/baseline-after-team-query/`.

### Optimización 3: simular resultados y avanzar el torneo por lote

**Cambio aplicado:** `SimulatePendingResultsAsync()` ahora calcula y persiste juntos los resultados pendientes de una ronda y ejecuta la progresión una vez por lote. `UpdateRangeAsync()` reutiliza entidades ya rastreadas por EF Core para evitar conflictos y lecturas repetidas. `AdvanceTournamentAsync()` reutiliza la colección de partidos ya cargada en el torneo, en vez de volver a consultar la misma tabla. Se añadió una prueba de delegados que verifica que un torneo híbrido termina y asigna campeón.

La primera prueba de integración detectó un conflicto de identidad en el `ChangeTracker` al procesar la siguiente ronda. Se corrigió haciendo merge por ID con las entidades rastreadas. Esa corrida fallida se descartó; sus registros `load-*` se eliminaron únicamente de la base temporal aislada. El humo posterior pasó tanto en formato híbrido como Round Robin y dejó la BD vacía.

**Baseline estándar final (5 usuarios, 8 equipos, 2 minutos; tres corridas limpias):**

| Métrica | Baseline original | Resultado final | Meta provisional | Estado |
| --- | ---: | ---: | ---: | --- |
| Throughput HTTP mediano | 131.29 req/s | 138.28 req/s | ≥ 124.7 req/s | **Cumple** |
| HTTP p95 agregado mediano | 6 ms | 5 ms | — | Mejora |
| p95 mediano del ciclo | 220 ms | 130 ms | ≤ 187 ms | **Cumple** |
| Fallos HTTP | 0 / 47,190 | 0 / 49,301 | ≤ 1 % | **Cumple** |
| `simulate-results` p95 mediano | 84 ms | 12 ms | — | −85.7 % |

Las tres ejecuciones terminaron con cero fallos de HTTP/ciclo y las cuatro tablas de negocio quedaron vacías tras cada corrida. Los CSV están en `performance/evidence/baseline-after-batch/`. Con estas mediciones, las tres metas provisionales acordadas quedan satisfechas para la carga y topología de referencia.

La última ejecución de `dotnet test RoundBatman.slnx` pasó para Domain (17), Repositories (22), Delegates (31) y API (22), incluida la prueba de reintento de nombres duplicados y los tests de validación y manejo de errores. No persiste la advertencia de versiones EF Core Relational 10.0.4/10.0.12: se fijó la versión 10.0.12 en el proyecto de repositorios. La validación funcional de API se complementó con los perfiles Locust y el humo contra PostgreSQL aislado.

## 4. Rendimiento en nodos

### Topología medida

Se creó un clúster aislado con kind, separado del stack Compose del baseline, para no mezclar datos ni mediciones. La API se expuso en `localhost:8081`; Compose permaneció en `localhost:8080`.

| Elemento | Configuración |
| --- | --- |
| Clúster | `round-batman-multi`, Kubernetes v1.37.0, kind v0.33.0 sobre Podman rootless |
| Nodos | 1 control-plane y 2 workers: `round-batman-multi-worker` y `-worker2` |
| API | 2 réplicas de `localhost/round-batman:dev`, con anti-afinidad preferida y `topologySpreadConstraints` |
| Distribución de réplicas | Una réplica por worker; el control-plane no recibe cargas por su taint |
| PostgreSQL | 1 pod (`round-batman-db-0`) con volumen persistente, programado en `round-batman-multi-worker2` |
| Observabilidad | kube-prometheus-stack en `monitoring`; ServiceMonitor de la API y dashboard con paneles por pod y por nodo |
| Generador | Locust 2.47.0 en el host, contra `http://localhost:8081` |

La definición reproducible está en `kind-multinode.yml`, el despliegue en `kubernetes/` y el detalle de cada corrida en [`performance/evidence/multinode-kind/README.md`](performance/evidence/multinode-kind/README.md).

**Limitación importante:** los tres nodos de kind son contenedores sobre el mismo host físico (Ryzen 9 9900X, 24 CPU lógicas, 60 GiB). El reparto es lógico, no hay aislamiento real de CPU, red o disco entre nodos, y PostgreSQL comparte el worker2 con una réplica de la API. Las conclusiones describen esta topología y no deben extrapolarse a un clúster con hardware separado.

### Evidencia de uso de múltiples nodos

Prometheus confirmó dos targets `up` para la API, uno por pod, y el conteo de pods por nodo mostró `1` en cada worker. El `EndpointSlice` del servicio incluyó las dos direcciones de pod, de modo que el tráfico no se dirigió a una sola réplica.

El balanceo de kube-proxy es por conexión, no por petición. Con el keep-alive de Locust, la ventana de referencia de 5 usuarios repartió **32,105** peticiones a una réplica y **15,794** a la otra (67 % / 33 %); a 150 usuarios el reparto se acercó a 53 % / 47 %. En la carga de 150 usuarios cada réplica registró un p95 HTTP de aproximadamente **8 ms**, por lo que la réplica menos cargada no estaba ociosa ni actuaba solo como respaldo.

### Carga de referencia: 1 vs 2 réplicas

Se repitió exactamente la carga del baseline: formato híbrido, 5 usuarios, 1 usuario/s de llegada, 8 equipos por torneo, 2 minutos, `--stop-timeout 60` y tres corridas por configuración. La base de datos se verificó vacía antes y después de cada corrida.

| Configuración | Corridas | Solicitudes | Fallos | HTTP req/s mediana | HTTP p95 | Ciclo promedio mediano | Ciclo p95 mediano |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 réplica (imagen final) | 3 | 47,577 | 0 (0 %) | 134.91 | 6 ms | 129.1 ms | 140 ms |
| 2 réplicas (imagen final) | 3 | 48,052 | 0 (0 %) | 134.64 | 6 ms | 127.6 ms | 150 ms |
| Compose optimizado (referencia) | 3 | 49,301 | 0 (0 %) | 138.28 | 5 ms | — | 130 ms |

Ambas configuraciones cumplen las metas provisionales: throughput superior a 124.7 req/s, p95 de ciclo inferior a 187 ms y 0 % de fallos. La diferencia de throughput entre 1 y 2 réplicas (**+0.1 %**) está dentro de la variación entre corridas y no se presenta como ganancia de escalamiento. Con 5 usuarios y una espera de 1–3 s entre ciclos, el ritmo lo fija la carga cerrada, no la capacidad de la API.

Frente a Compose, el clúster pierde alrededor de 3 % de throughput y suma 10 ms al p95 del ciclo. Se atribuye al overhead de red de kind, a los nodos contenedorizados y al stack de monitoreo activo; no es una regresión del código, que es la misma imagen. La comparación sirve para verificar que las optimizaciones conservan sus metas en Kubernetes, no para igualar topologías distintas.

### Pruebas de saturación

Para encontrar el punto donde la API deja de estar sobrada se aumentó la concurrencia manteniendo el mismo escenario y tamaño de torneo.

**40 usuarios, 1 minuto (corridas exploratorias, previas a la corrección de concurrencia):**

| Configuración | Solicitudes | Fallos | HTTP req/s mediana | HTTP p95 | Ciclo p95 mediano |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 réplica | 184,356 | 4 (0.0022 %) | 1,035.38 | 6 ms | 190 ms |
| 2 réplicas | 184,961 | 2 (0.0011 %) | 1,044.88 | 6 ms | 190 ms |

El throughput se mantiene en torno a **1,040 req/s** con una o dos réplicas. No es un techo del servidor: Locust consumió solo **0.47 núcleos** y la latencia HTTP siguió en 6 ms. La causa es la ley de Little: 40 usuarios con espera de 1–3 s producen un número acotado de ciclos por segundo, independientemente de la capacidad adicional. Los pocos fallos de esta tabla eran la carrera de nombres que se corrigió después.

**150 usuarios, 1 minuto:**

| Configuración | Solicitudes | Fallos | HTTP req/s mediana | HTTP p95 | Ciclo p95 mediano |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 réplica (imagen final) | 3 | 473,162 | 0 (0 %) | 2,599.55 | 33 ms | 1,600 ms |
| 2 réplicas, antes de corregir el pool | 3 | 444,152 | 76 (0.017 %) | 2,460.48 | 38 ms | 1,700 ms |
| 2 réplicas (imagen final) | 3 | 451,171 | 0 (0 %) | 2,507.27 | 34 ms | 1,600 ms |

A esta concurrencia el sistema se satura: el p95 del ciclo sube a 1.4–1.9 s y el throughput converge alrededor de 2,500 req/s. Con dos réplicas, la API usó aproximadamente **0.8–1.3 núcleos por nodo** y PostgreSQL **1.2–1.8 núcleos**; el CPU agregado de los tres nodos se mantuvo en **29–32 %**. El cuello de botella es la base de datos única y la serialización de escrituras del ciclo completo, no la CPU de las réplicas de API.

La primera tanda con 2 réplicas reveló un problema de escalamiento: cada proceso Npgsql abría hasta 100 conexiones por defecto, de modo que dos réplicas podían superar `max_connections=100` (97 utilizables). PostgreSQL registró `FATAL: sorry, too many clients already` y la API devolvió 503 en `GET /health/db`. Se fijó `Maximum Pool Size=40` por réplica en `kubernetes/api.yml`; los picos observados quedaron en **69–74** conexiones y desaparecieron los 503 y los FATAL. La regla documentada es `réplicas × tamaño de pool < ~97`; con tres réplicas habría que bajar a 30 o usar un pooler externo.

Las dos corridas pre-corrección que sufrieron los 503 dejaron 136 registros de escenarios abortados en el volumen aislado; se eliminaron antes de la serie post-corrección. Después de corregir el pool y la carrera de nombres, las tres corridas de 150 usuarios con 2 réplicas terminaron con **0 fallos y las tablas de negocio en cero**.

Incluso con la imagen final, 1 réplica fue ligeramente más rápida que 2 en este flujo (2,600 vs 2,507 req/s). Es consistente con un flujo intensivo en escrituras sobre un solo PostgreSQL: agregar réplicas de API añade conexiones y contención, pero no capacidad de base de datos. Las réplicas sí aportan disponibilidad y reparten la CPU de la API, no throughput en este escenario.

### Escalamiento de lectura

El flujo anterior mezcla lecturas y escrituras, por lo que el PostgreSQL único domina. Para medir el efecto de las réplicas en un trabajo donde la API sí es el recurso escaso, se sembró un torneo Round Robin de **32 equipos y 496 partidos** (20 completados) con `load_test/seed_read_fixture.py` y se ejecutó `load_test/tournament_read_profile.py` contra ese fixture.

Condiciones: **400 usuarios**, espera de 0.1–0.2 s, 60 s, **3 corridas por configuración**, mismo fixture y mismo clúster. Locust se ejecutó con **4 procesos** (`--processes 4`) para que el generador no fuera el cuello de botella: con un solo proceso la CPU del cliente limitaba la prueba a ~830 req/s y emitía una advertencia de CPU alta.

| Configuración | Corridas | Solicitudes | Fallos | HTTP req/s mediana | HTTP p95 | Latencia promedio mediana |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 réplica | 3 | 242,793 | 0 (0 %) | 1,343.03 | 180 ms | 89.1 ms |
| 2 réplicas | 3 | 288,738 | 0 (0 %) | 1,592.34 | 110 ms | 51.9 ms |
| **Cambio** | — | — | — | **+18.6 %** | **−38.9 %** | **−41.7 %** |

En esta carga, las dos réplicas sí mejoran el rendimiento: **+18.6 % de throughput** y **−38.9 % en el p95** con el mismo número de usuarios y el mismo fixture. La CPU confirma el reparto: con una réplica, un solo nodo consumió **10.0–12.8 núcleos**; con dos, cada nodo consumió **4.3–6.8 núcleos** y PostgreSQL se mantuvo en **2.1–2.4 núcleos**. El límite pasó de un proceso de API serializando respuestas grandes (cada `GET /tournaments/{id}` ronda los 285 kB) a dos procesos en nodos distintos.

La diferencia con el flujo de escritura es la conclusión central del análisis: **el escalamiento horizontal de la API ayuda cuando el trabajo es de lectura/CPU de serialización, pero no cuando el cuello de botella es la base de datos única y las escrituras**.

### Hallazgo de concurrencia y corrección

Las pruebas de saturación reprodujeron el HTTP 500 aislado que se había observado tras la primera optimización. La causa quedó confirmada en el log de PostgreSQL: dos peticiones concurrentes a `POST /teams/generate` leen los nombres existentes antes de insertar, eligen el mismo nombre y la segunda viola el índice único `IX_Teams_Name`.

Se corrigió en tres capas:

- `PostgresTeamRepository.AddAsync()` detecta la violación `23505` de `IX_Teams_Name`, desadjunta la entidad fallida y lanza `DuplicateTeamNameException`.
- `TeamDelegate.GenerateAsync()` reintenta hasta ocho veces con un nombre nuevo; el nombre rechazado queda marcado como ocupado para no repetirlo.
- `ExceptionHandlingMiddleware` traduce la excepción a **409 Conflict** cuando el duplicado viene de una creación explícita.

Se añadió una prueba de reintento en `TeamDelegateTests`; la suite pasó con Domain (17), Repositories (22), Delegates (**31**) y API (**22**), incluida la prueba de reintento. En la revalidación de 150 usuarios, las tres corridas con 2 réplicas terminaron con **0 fallos sobre 451,171 solicitudes**.

### Conclusión de rendimiento multi-nodo

- **Uso de múltiples nodos comprobado:** dos réplicas de API en workers distintos, ambas sirviendo tráfico, con targets `up`, reparto por conexión y métricas por pod y por nodo.
- **Carga de referencia:** 134.64 req/s mediano, p95 HTTP 6 ms, p95 de ciclo 150 ms y 0 fallos con 2 réplicas; cumple las tres metas provisionales en el clúster.
- **Escalamiento de lectura:** 2 réplicas mejoran **+18.6 %** el throughput y reducen **−38.9 %** el p95 frente a 1 réplica, con el mismo generador y fixture.
- **Escalamiento de escritura:** no mejora el throughput. A 150 usuarios el límite es el PostgreSQL único y las escrituras; 2 réplicas rinden prácticamente igual que 1 (2,507 vs 2,600 req/s) y con mayor latencia de ciclo.
- **Aprendizaje operativo:** escalar réplicas sin acotar el pool de conexiones agota PostgreSQL y produce 503; el límite por réplica es parte obligatoria del despliegue multi-nodo. La carrera de nombres también se corrigió y se validó a 150 usuarios.
- **Siguiente cuello de botella:** para el flujo de escritura habría que escalar o particionar la base de datos, reducir escrituras por ciclo o separar lecturas; añadir réplicas de API por sí solo no lo resuelve.

La evidencia cruda de esta sección está en [`performance/evidence/multinode-kind/`](performance/evidence/multinode-kind/), con los CSV de Locust y las consultas instantáneas a Prometheus. Las corridas finales y las de escalamiento de lectura están en `performance/evidence/multinode-kind/final/`. Las tablas consolidadas para reutilizar en LaTeX están en [`performance/medians.csv`](performance/medians.csv) (una fila por configuración) y [`performance/summary.csv`](performance/summary.csv) (una fila por corrida); ambas se regeneran con `python3 reports/performance/summarize.py`.

### Cobertura de los criterios de evaluación

| Criterio | Evidencia en este reporte |
| --- | --- |
| 1. Baseline documentado | Entorno, condiciones, comando, tres corridas y metas en la sección 1; CSV en `performance/evidence/baseline/`. |
| 2. Optimizaciones identificadas | Candidatos, justificación y verificación con planes en la sección 2. |
| 3. Implementación reproducible en BD/código | Cambios de código en la sección 3, índices verificados con fixture y scripts en `load_test/`; pruebas `dotnet test` y evidencia en `performance/evidence/`. |
| 4. Análisis de rendimiento multi-nodo | Topología, distribución de réplicas, métricas por pod/nodo, saturación, límite de conexiones, escalamiento de lectura y conclusión en la sección 4; CSV y snapshots en `performance/evidence/multinode-kind/` y `.../final/`. |
