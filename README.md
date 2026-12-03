# Round-Batman

Tournament manager (round robin and hybrid group + knockout) built with an
ASP.NET Core API, PostgreSQL and a static web client.

## Requirements

| Tool | Needed for | Required |
| --- | --- | --- |
| [Podman](https://podman.io/docs/installation) + Podman Compose (or Docker + Docker Compose) | Running the API and database in containers | Yes |
| [Python 3](https://www.python.org/downloads/) | Serving the web client, Locust load tests | Yes, for the web UI |
| [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) | Running the API outside containers and the tests | Optional |
| [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) + [kubectl](https://kubernetes.io/docs/tasks/tools/) | Local Kubernetes, single or multi-node | Optional |
| [Helm 3](https://helm.sh/docs/intro/install/) | Prometheus + Grafana monitoring on kind | Optional |
| [fzf](https://github.com/junegunn/fzf#installation) | Nicer menus in `./dev.sh` | Optional |

## Quick start (Compose)

```bash
cp .env.example .env              # set POSTGRES_PASSWORD
podman compose up --build -d      # or: docker compose up --build -d
```

The API starts on <http://localhost:8080>, applies the database migrations on
startup and keeps the data in a named volume. Check it with:

```bash
curl http://localhost:8080/health      # API is up
curl http://localhost:8080/health/db   # API can reach PostgreSQL
```

Start the web client in another terminal and open <http://localhost:5500>:

```bash
cd client && python3 -m http.server 5500
```

Stop everything with `podman compose down` (add `--volumes` to delete the data).

> **Shortcut:** `./dev.sh` is an interactive menu that does all of the above
> (Compose or kind), plus the web client and Locust.

## Run the API without containers (optional)

Needs the .NET 10 SDK and a reachable PostgreSQL.

```bash
dotnet run --project src/RoundBatman.Api/RoundBatman.Api.csproj --launch-profile http
dotnet test RoundBatman.slnx
```

The API listens on <http://localhost:5227>. In the web client, set
**URL de la API** to that address.

## Kubernetes with kind (optional)

### Single node

```bash
kind create cluster --name kind --config kind.yml

podman build -f Containerfile -t localhost/round-batman:dev .
podman save --format docker-archive -o /tmp/round-batman.tar localhost/round-batman:dev
kind load image-archive /tmp/round-batman.tar --name kind

kubectl apply -f kubernetes/namespace.yml
kubectl apply -f database/postgres-secret.yml -f database/postgres.yml
kubectl -n round-batman rollout status statefulset/round-batman-db --timeout=180s
kubectl apply -f kubernetes/app-config.yml -f kubernetes/api.yml
kubectl -n round-batman rollout status deployment/round-batman-api --timeout=180s
```

The API is published on <http://localhost:8080>. With Docker instead of
Podman, use `docker build` and `kind load docker-image localhost/round-batman:dev`.

### Multi-node (1 control plane + 2 workers)

Uses `kind-multinode.yml` and publishes the API on <http://localhost:8081>, so
it can run next to Compose.

```bash
# Rootless Podman needs the delegated scope; with Docker just run `kind create ...`.
KIND_EXPERIMENTAL_PROVIDER=podman systemd-run --scope --user -p Delegate=yes -- \
  kind create cluster --name round-batman-multi --config kind-multinode.yml

podman build -f Containerfile -t localhost/round-batman:dev .
podman save --format docker-archive -o /tmp/round-batman.tar localhost/round-batman:dev
KIND_EXPERIMENTAL_PROVIDER=podman kind load image-archive /tmp/round-batman.tar --name round-batman-multi

kubectl config use-context kind-round-batman-multi
kubectl apply -f kubernetes/namespace.yml
kubectl apply -f database/postgres-secret.yml -f database/postgres.yml
kubectl -n round-batman rollout status statefulset/round-batman-db --timeout=180s
kubectl apply -f kubernetes/app-config.yml -f kubernetes/api.yml
kubectl apply -f kubernetes/api-multinode-patch.yml   # 2 replicas spread across workers
kubectl -n round-batman rollout status deployment/round-batman-api --timeout=180s
```

### Clean up

```bash
kubectl delete namespace round-batman      # app + database data
kind delete cluster --name kind            # or --name round-batman-multi
```

`ErrImageNeverPull` means the image was not loaded into that cluster with the
exact `localhost/round-batman:dev` tag.

## More documentation

- [`database/README.md`](database/README.md): database-only workflow and resetting data.
- [`kubernetes/monitoring/README.md`](kubernetes/monitoring/README.md): Prometheus and Grafana on kind.
- [`load_test/README.md`](load_test/README.md): Locust load tests.
- [`reports/README.md`](reports/README.md): performance report and how to reproduce it.
