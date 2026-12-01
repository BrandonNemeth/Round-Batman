#!/usr/bin/env bash
# Interactive local development launcher for Round-Batman.
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
NAMESPACE="round-batman"
KIND_CONTEXT="kind-kind"
KIND_CLUSTER="kind"
IMAGE="localhost/round-batman:dev"
API_PORT=8080
UI_PORT=5500
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/round-batman"
SELECTED=""
REPLY=""
LAST_ERROR=""

if [[ -t 1 ]]; then
  C_CYAN=$'\033[1;36m'
  C_GREEN=$'\033[1;32m'
  C_YELLOW=$'\033[1;33m'
  C_RED=$'\033[1;31m'
  C_DIM=$'\033[2m'
  C_PANEL=$'\033[48;5;235m\033[38;5;81m'
  C_RESET=$'\033[0m'
else
  C_CYAN="" C_GREEN="" C_YELLOW="" C_RED="" C_DIM="" C_PANEL="" C_RESET=""
fi

NEWT_COLORS_DARK='root=lightgray,black
roottext=lightgray,black
window=lightgray,darkgray
border=cyan,black
title=lightcyan,darkgray
textbox=lightgray,black
button=white,blue
actbutton=black,cyan
compactbutton=lightgray,darkgray
listbox=lightgray,black
actlistbox=white,blue
label=lightgray,darkgray
entry=white,black
disentry=gray,darkgray
checkbox=lightgray,black
actcheckbox=white,blue
helpline=lightgray,black'

whiptail_ui() {
  NEWT_COLORS="$NEWT_COLORS_DARK" whiptail "$@"
}

say() {
  local color="${2:-}"
  if [[ -n "$color" ]]; then
    printf '%s%s%s\n' "$color" "$1" "$C_RESET"
  else
    printf '%s\n' "$1"
  fi
}

show_banner() {
  printf '\n%s+------------------------------------------------------+%s\n' "$C_PANEL" "$C_RESET"
  printf '%s|  ROUND-BATMAN  Local development console             |%s\n' "$C_PANEL" "$C_RESET"
  printf '%s+------------------------------------------------------+%s\n' "$C_PANEL" "$C_RESET"
}

menu_select() {
  local title="$1"
  shift
  local -a options=("$@")
  local -a labels=()
  local index
  for ((index = 1; index < ${#options[@]}; index += 2)); do
    labels+=("${options[index]}")
  done

  if command -v whiptail >/dev/null 2>&1 && [[ -t 0 && -t 1 ]]; then
    SELECTED="$(whiptail_ui --title 'ROUND-BATMAN' --menu "$title" 20 78 10 "${options[@]}" 3>&1 1>&2 2>&3)" || return 1
    return 0
  fi

  printf '\n%s\n' "$title" >&2
  PS3="Select an option: "
  select label in "${labels[@]}"; do
    if [[ -n "${label:-}" ]]; then
      index=$((REPLY - 1))
      SELECTED="${options[$((index * 2))]}"
      return 0
    fi
    say "Enter a number from 1 to ${#labels[@]}." "$C_YELLOW" >&2
  done
  return 1
}

read_value() {
  local prompt="$1"
  local default="${2:-}"
  local answer
  if command -v whiptail >/dev/null 2>&1 && [[ -t 0 && -t 1 ]]; then
    answer="$(whiptail_ui --title 'ROUND-BATMAN' --inputbox "$prompt" 10 76 "$default" 3>&1 1>&2 2>&3)" || return 1
  else
    read -r -p "$prompt [$default]: " answer || return 1
    answer="${answer:-$default}"
  fi
  REPLY="$answer"
}

read_secret() {
  local prompt="$1"
  local answer
  if command -v whiptail >/dev/null 2>&1 && [[ -t 0 && -t 1 ]]; then
    answer="$(whiptail_ui --title 'ROUND-BATMAN' --passwordbox "$prompt" 10 76 3>&1 1>&2 2>&3)" || return 1
  else
    IFS= read -r -s -p "$prompt: " answer || return 1
    printf '\n'
  fi
  REPLY="$answer"
}

confirm_action() {
  local prompt="$1"
  if command -v whiptail >/dev/null 2>&1 && [[ -t 0 && -t 1 ]]; then
    whiptail_ui --title 'ROUND-BATMAN' --yesno "$prompt" 10 76
    return $?
  fi
  local answer
  read -r -p "$prompt [Y/n]: " answer || return 1
  [[ -z "$answer" || "$answer" == [Yy]* ]]
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || {
    LAST_ERROR="Required command not found: $1"
    return 1
  }
}

# Read POSTGRES_PASSWORD from the environment or the .env file written by this script.
read_env_password() {
  if [[ -n "${POSTGRES_PASSWORD:-}" ]]; then
    REPLY="$POSTGRES_PASSWORD"
    return 0
  fi

  local line key value
  [[ -f "$ROOT/.env" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"
    [[ "$line" == export\ * ]] && line="${line#export }"
    [[ "$line" == *=* ]] || continue
    key="${line%%=*}"
    [[ "$key" == "POSTGRES_PASSWORD" ]] || continue
    value="${line#*=}"
    value="${value%"${value##*[![:space:]]}"}"
    if [[ ${#value} -ge 2 && "$value" == \'*\' ]]; then
      value="${value:1:${#value}-2}"
      value="${value//\\\'/\'}"
      value="${value//\\\\/\\}"
    elif [[ ${#value} -ge 2 && "$value" == \"*\" ]]; then
      value="${value:1:${#value}-2}"
    fi
    REPLY="$value"
    return 0
  done < "$ROOT/.env"
  return 1
}

write_env_password() {
  local password="$1"
  local escaped="$password"
  local temp_file
  escaped="${escaped//\\/\\\\}"
  escaped="${escaped//\'/\\\'}"
  umask 077
  temp_file="$(mktemp "$ROOT/.env.XXXXXX")" || {
    LAST_ERROR="Could not create a temporary .env file."
    return 1
  }
  if [[ -f "$ROOT/.env" ]]; then
    sed -E '/^[[:space:]]*(export[[:space:]]+)?POSTGRES_PASSWORD=/d' "$ROOT/.env" > "$temp_file" || {
      rm -f -- "$temp_file"
      LAST_ERROR="Could not preserve the existing .env settings."
      return 1
    }
  fi
  printf "POSTGRES_PASSWORD='%s'\n" "$escaped" >> "$temp_file" || {
    rm -f -- "$temp_file"
    LAST_ERROR="Could not write the PostgreSQL password."
    return 1
  }
  chmod 600 "$temp_file" && mv -f -- "$temp_file" "$ROOT/.env" || {
    rm -f -- "$temp_file"
    LAST_ERROR="Could not secure the .env file."
    return 1
  }
}

ensure_password() {
  local password confirmation
  if read_env_password; then
    password="$REPLY"
    [[ -n "$password" ]] || {
      LAST_ERROR="POSTGRES_PASSWORD in .env is empty."
      return 1
    }
    export POSTGRES_PASSWORD="$password"
    return 0
  fi

  say "PostgreSQL password will be saved in the ignored .env file (permissions 600)." "$C_YELLOW"
  while true; do
    read_secret "PostgreSQL password" || return 1
    password="$REPLY"
    read_secret "Confirm password" || return 1
    confirmation="$REPLY"
    if [[ -z "$password" ]]; then
      say "The password cannot be empty." "$C_RED"
    elif [[ "$password" != "$confirmation" ]]; then
      say "Passwords did not match." "$C_RED"
    elif [[ "$password" == *$'\n'* || "$password" == *$'\r'* ]]; then
      say "Newlines are not supported in the password." "$C_RED"
    else
      break
    fi
  done
  write_env_password "$password" || return 1
  export POSTGRES_PASSWORD="$password"
}

compose_command() {
  require_command podman || return 1
  if [[ -z "${POSTGRES_PASSWORD:-}" ]]; then
    if read_env_password; then
      export POSTGRES_PASSWORD="$REPLY"
    else
      export POSTGRES_PASSWORD="unused-for-compose-command"
    fi
  fi
  if command -v podman-compose >/dev/null 2>&1; then
    (cd "$ROOT" && podman-compose "$@") || {
      LAST_ERROR="Podman Compose failed."
      return 1
    }
  else
    (cd "$ROOT" && podman compose "$@") || {
      LAST_ERROR="Podman Compose failed."
      return 1
    }
  fi
}

compose_project_containers() {
  local ids
  ids="$(compose_command ps -q)" || return 1
  REPLY="$ids"
}

choose_runtime() {
  menu_select "Choose an environment" \
    kind "Kubernetes (kind)" \
    compose "Podman Compose" || return 1
  REPLY="$SELECTED"
}

choose_components() {
  menu_select "Choose which components to start or stop" \
    all "Database + API" \
    database "Database only" \
    api "API (starts database too)" || return 1
  REPLY="$SELECTED"
}

ensure_kind_cluster() {
  require_command kind || return 1
  require_command kubectl || return 1
  local clusters
  clusters="$(kind get clusters 2>/dev/null)" || clusters=""
  if ! grep -Fxq "$KIND_CLUSTER" <<< "$clusters"; then
    say "Creating the local kind cluster..." "$C_YELLOW"
    kind create cluster --name "$KIND_CLUSTER" --config "$ROOT/kind.yml" || {
      LAST_ERROR="Could not create the kind cluster."
      return 1
    }
  else
    say "Using existing kind cluster '$KIND_CLUSTER'." "$C_GREEN"
  fi
}

apply_kind_secret() {
  local password="$1" encoded
  encoded="$(printf '%s' "$password" | base64 | tr -d '\n')"
  printf '{"apiVersion":"v1","kind":"Secret","metadata":{"name":"round-batman-db-credentials","namespace":"%s"},"type":"Opaque","data":{"password":"%s"}}\n' \
    "$NAMESPACE" "$encoded" |
    kubectl --context "$KIND_CONTEXT" apply -f - || {
      LAST_ERROR="Could not apply the database Secret to kind."
      return 1
    }
}

build_and_load_api() {
  local archive
  require_command podman || return 1
  require_command kind || return 1
  archive="$(mktemp "${TMPDIR:-/tmp}/round-batman-image.XXXXXX.tar")" || {
    LAST_ERROR="Could not create a temporary image archive."
    return 1
  }
  if ! (cd "$ROOT" && podman build -f Containerfile -t "$IMAGE" .); then
    rm -f -- "$archive"
    LAST_ERROR="Could not build the API image."
    return 1
  fi
  if ! podman save --format docker-archive -o "$archive" "$IMAGE"; then
    rm -f -- "$archive"
    LAST_ERROR="Could not save the API image for kind."
    return 1
  fi
  if ! kind load image-archive "$archive" --name "$KIND_CLUSTER"; then
    rm -f -- "$archive"
    LAST_ERROR="Could not load the API image into kind."
    return 1
  fi
  rm -f -- "$archive"
}

start_kind() {
  local components="$1" password
  ensure_kind_cluster || return 1
  ensure_password || return 1
  password="$POSTGRES_PASSWORD"
  kubectl --context "$KIND_CONTEXT" apply -f "$ROOT/kubernetes/namespace.yml" || {
    LAST_ERROR="Could not apply the Round-Batman namespace."
    return 1
  }
  apply_kind_secret "$password" || return 1

  if [[ "$components" == all || "$components" == database || "$components" == api ]]; then
    kubectl --context "$KIND_CONTEXT" apply -f "$ROOT/database/postgres.yml" || {
      LAST_ERROR="Could not apply PostgreSQL resources."
      return 1
    }
    say "Waiting for PostgreSQL..." "$C_YELLOW"
    kubectl --context "$KIND_CONTEXT" -n "$NAMESPACE" rollout status statefulset/round-batman-db --timeout=180s || {
      LAST_ERROR="PostgreSQL did not become ready."
      return 1
    }
  fi

  if [[ "$components" == all || "$components" == api ]]; then
    build_and_load_api || return 1
    kubectl --context "$KIND_CONTEXT" apply -f "$ROOT/kubernetes/app-config.yml" || return 1
    kubectl --context "$KIND_CONTEXT" apply -f "$ROOT/kubernetes/api.yml" || return 1
    say "Waiting for the API..." "$C_YELLOW"
    kubectl --context "$KIND_CONTEXT" -n "$NAMESPACE" rollout status deployment/round-batman-api --timeout=180s || {
      LAST_ERROR="The API did not become ready."
      return 1
    }
    say "API: http://localhost:${API_PORT} (health: /health/db)" "$C_GREEN"
  fi
}

stop_kind() {
  local components="$1" resource retention="preserve" namespace_exists db_pod pvc
  local -a resources
  require_command kubectl || return 1
  case "$components" in
    all)
      resources=(deployment/round-batman-api statefulset/round-batman-db)
      menu_select "Stop the full kind stack. What should happen to PostgreSQL data?" \
        preserve "Scale down and preserve database volume" \
        delete "Scale down and permanently delete database volume" \
        cancel "Cancel" || return 0
      retention="$SELECTED"
      if [[ "$retention" == cancel ]]; then
        say "Stop cancelled; the workloads and data are unchanged." "$C_YELLOW"
        return 0
      fi
      if [[ "$retention" == delete ]] && ! confirm_action "PERMANENTLY delete all PostgreSQL data? This cannot be undone."; then
        say "Database volume was preserved; stop cancelled." "$C_YELLOW"
        return 0
      fi
      ;;
    api) resources=(deployment/round-batman-api) ;;
    database) resources=(statefulset/round-batman-db) ;;
    *) LAST_ERROR="Unknown kind component: $components"; return 1 ;;
  esac
  for resource in "${resources[@]}"; do
    local found
    found="$(kubectl --context "$KIND_CONTEXT" -n "$NAMESPACE" get "$resource" --ignore-not-found -o name 2>/dev/null)" || found=""
    if [[ -n "$found" ]]; then
      kubectl --context "$KIND_CONTEXT" -n "$NAMESPACE" scale --replicas=0 "$resource" || {
        LAST_ERROR="Could not scale down $resource."
        return 1
      }
    fi
  done

  if [[ "$components" == all && "$retention" == delete ]]; then
    namespace_exists="$(kubectl --context "$KIND_CONTEXT" get namespace "$NAMESPACE" --ignore-not-found -o name 2>/dev/null)" || namespace_exists=""
    if [[ -n "$namespace_exists" ]]; then
      db_pod="$(kubectl --context "$KIND_CONTEXT" -n "$NAMESPACE" get pod round-batman-db-0 --ignore-not-found -o name 2>/dev/null)" || db_pod=""
      if [[ -n "$db_pod" ]]; then
        kubectl --context "$KIND_CONTEXT" -n "$NAMESPACE" wait --for=delete pod/round-batman-db-0 --timeout=120s || {
          LAST_ERROR="PostgreSQL pod did not stop; database volume was not deleted."
          return 1
        }
      fi
      pvc="$(kubectl --context "$KIND_CONTEXT" -n "$NAMESPACE" get pvc data-round-batman-db-0 --ignore-not-found -o name 2>/dev/null)" || pvc=""
      if [[ -n "$pvc" ]]; then
        kubectl --context "$KIND_CONTEXT" -n "$NAMESPACE" delete pvc data-round-batman-db-0 || {
          LAST_ERROR="Could not delete the PostgreSQL volume claim."
          return 1
        }
      fi
    fi
    say "Scaled down. The PostgreSQL volume and all tournament data were deleted." "$C_GREEN"
  else
    say "Scaled down. Persistent database storage and the kind cluster were kept." "$C_GREEN"
  fi
}

compose_components() {
  case "$1" in
    all) REPLY="" ;;
    database) REPLY="postgres" ;;
    api) REPLY="api" ;;
    *) LAST_ERROR="Unknown Compose component: $1"; return 1 ;;
  esac
}

start_compose() {
  local components="$1"
  local -a args
  ensure_password || return 1
  compose_components "$components" || return 1
  args=(up -d)
  [[ -n "$REPLY" ]] && args+=("$REPLY")
  compose_command "${args[@]}" || return 1
  if [[ "$components" != database ]]; then
    say "API: http://localhost:${API_PORT} (health: /health/db)" "$C_GREEN"
  fi
}

stop_compose() {
  local components="$1" service containers retention
  compose_project_containers || return 1
  containers="$REPLY"
  if [[ -z "${containers//[[:space:]]/}" ]]; then
    say "Compose is already stopped; no containers or database data were changed." "$C_YELLOW"
    return 0
  fi

  if [[ "$components" == all ]]; then
    menu_select "Stop the full stack. What should happen to PostgreSQL data?" \
      preserve "Stop services and preserve database volume" \
      delete "Stop services and permanently delete database volume" \
      cancel "Cancel" || return 0
    retention="$SELECTED"
    if [[ "$retention" == cancel ]]; then
      say "Stop cancelled; the stack and data are unchanged." "$C_YELLOW"
      return 0
    fi
    if [[ "$retention" == delete ]]; then
      if ! confirm_action "PERMANENTLY delete all PostgreSQL data? This cannot be undone."; then
        say "Database volume was preserved; stop cancelled." "$C_YELLOW"
        return 0
      fi
      compose_command down --volumes || return 1
      say "Stopped. The PostgreSQL volume and all tournament data were deleted." "$C_GREEN"
    else
      compose_command down || return 1
      say "Stopped. The PostgreSQL volume was preserved; choose Delete to start fresh." "$C_GREEN"
    fi
  else
    service="$components"
    [[ "$service" == database ]] && service=postgres
    compose_command stop "$service" || return 1
    say "Stopped $service. The PostgreSQL volume was preserved." "$C_GREEN"
  fi
}

show_status() {
  local runtime="$1"
  if [[ "$runtime" == kind ]]; then
    kubectl --context "$KIND_CONTEXT" -n "$NAMESPACE" get pods,services,pvc || {
      LAST_ERROR="Could not read kind status."
      return 1
    }
  else
    compose_command ps || return 1
  fi
}

recent_matches_sql() {
  local limit="$1"
  cat <<SQL
SELECT
    tournament."Name" AS "Tournament",
    tournament."Id" AS "TournamentId",
    m."Id" AS "MatchId",
    m."CompletedAt" AS "CompletedAt",
    m."Stage" AS "Stage",
    m."Round" AS "Round",
    home."Name" AS "HomeTeam",
    m."Score_HomeTeamScore" AS "HomeScore",
    visitor."Name" AS "VisitorTeam",
    m."Score_VisitorTeamScore" AS "VisitorScore",
    CASE
        WHEN m."Score_HomeTeamScore" > m."Score_VisitorTeamScore" THEN home."Name"
        WHEN m."Score_HomeTeamScore" < m."Score_VisitorTeamScore" THEN visitor."Name"
        ELSE 'Draw'
    END AS "Winner"
FROM "Matches" AS m
JOIN "Tournaments" AS tournament ON tournament."Id" = m."TournamentId"
JOIN "Teams" AS home ON home."Id" = m."HomeTeamId"
JOIN "Teams" AS visitor ON visitor."Id" = m."VisitorTeamId"
WHERE m."CompletedAt" IS NOT NULL
ORDER BY m."CompletedAt" DESC, m."Id" ASC
LIMIT ${limit};
SQL
}

show_recent_matches() {
  local limit runtime sql_file sql
  while true; do
    read_value "Number of most recently completed matches" "20" || return 1
    limit="$REPLY"
    if [[ "$limit" =~ ^[0-9]+$ ]] && (( limit >= 1 && limit <= 10000 )); then
      break
    fi
    say "Enter a whole number between 1 and 10000." "$C_RED"
  done
  choose_runtime || return 1
  runtime="$REPLY"
  sql="$(recent_matches_sql "$limit")"
  sql_file="$(mktemp "${TMPDIR:-/tmp}/round-batman-query.XXXXXX")" || return 1
  printf '%s\n' "$sql" > "$sql_file"

  if command -v whiptail >/dev/null 2>&1 && [[ -t 0 && -t 1 ]]; then
    if ! whiptail_ui --title 'SQL preview' --textbox "$sql_file" 26 100; then
      rm -f -- "$sql_file"
      say "Query cancelled." "$C_YELLOW"
      return 0
    fi
  else
    printf '\n%sSQL to be executed:%s\n\n%s\n' "$C_CYAN" "$C_RESET" "$sql"
  fi
  rm -f -- "$sql_file"
  if ! confirm_action "Run this read-only query against the $runtime database?"; then
    say "Query cancelled." "$C_YELLOW"
    return 0
  fi

  if [[ "$runtime" == kind ]]; then
    kubectl --context "$KIND_CONTEXT" -n "$NAMESPACE" exec round-batman-db-0 -- \
      psql -X -U roundbatman -d roundbatman -P pager=off -c "$sql" || {
        LAST_ERROR="The SQL query failed in the kind database."
        return 1
      }
  else
    compose_command exec -T postgres psql -X -U roundbatman -d roundbatman -P pager=off -c "$sql" || {
      LAST_ERROR="The SQL query failed in the Compose database."
      return 1
    }
  fi
}

ui_state_file() {
  printf '%s/web-ui.state' "$STATE_DIR"
}

start_ui() {
  local port log_file pid_file pid
  pid_file="$(ui_state_file)"
  if [[ -f "$pid_file" ]]; then
    say "A Web UI process is already recorded. Try Stop Web UI first." "$C_YELLOW"
    return 0
  fi
  require_command python3 || return 1
  while true; do
    read_value "Web UI port" "$UI_PORT" || return 1
    port="$REPLY"
    if [[ "$port" =~ ^[0-9]+$ ]] && (( port >= 1 && port <= 65535 )); then
      break
    fi
    say "Enter a valid TCP port (1-65535)." "$C_RED"
  done
  mkdir -p "$STATE_DIR" || return 1
  chmod 700 "$STATE_DIR" || return 1
  log_file="$STATE_DIR/web-ui.log"
  nohup python3 -m http.server "$port" --bind 127.0.0.1 --directory "$ROOT/client" \
    >"$log_file" 2>&1 </dev/null &
  pid=$!
  for _ in {1..20}; do
    if ! kill -0 "$pid" 2>/dev/null; then
      LAST_ERROR="Web UI exited early; see $log_file"
      return 1
    fi
    if (echo >/dev/tcp/127.0.0.1/"$port") >/dev/null 2>&1; then
      printf '%s %s\n' "$pid" "$port" > "$pid_file"
      chmod 600 "$pid_file"
      say "Web UI started: http://localhost:${port}" "$C_GREEN"
      say "Set the UI API URL to http://localhost:${API_PORT} for kind/Compose." "$C_DIM"
      say "Log: $log_file" "$C_DIM"
      return 0
    fi
    sleep 0.1
  done
  kill "$pid" 2>/dev/null || true
  LAST_ERROR="Web UI did not open port $port; see $log_file"
  return 1
}

stop_ui() {
  local pid_file pid port cmdline
  pid_file="$(ui_state_file)"
  if [[ ! -f "$pid_file" ]]; then
    say "No Web UI process is recorded as running." "$C_YELLOW"
    return 0
  fi
  read -r pid port < "$pid_file" || {
    rm -f -- "$pid_file"
    say "Removed an invalid Web UI process record." "$C_YELLOW"
    return 0
  }
  if [[ ! "$pid" =~ ^[0-9]+$ || ! "$port" =~ ^[0-9]+$ ]]; then
    rm -f -- "$pid_file"
    say "Removed an invalid Web UI process record." "$C_YELLOW"
    return 0
  fi
  cmdline="$(ps -p "$pid" -o args= 2>/dev/null || true)"
  if [[ "$cmdline" != *"-m http.server $port"* || "$cmdline" != *"$ROOT/client"* ]]; then
    rm -f -- "$pid_file"
    say "The recorded Web UI is no longer running; removed its stale process record." "$C_YELLOW"
    return 0
  fi
  kill -TERM "$pid" 2>/dev/null || true
  rm -f -- "$pid_file"
  say "Web UI stopped." "$C_GREEN"
}

locust_executable() {
  local configured="$HOME/.venvs/round-batman-load/bin/locust"
  if [[ -x "$configured" ]]; then
    REPLY="$configured"
  elif command -v locust >/dev/null 2>&1; then
    REPLY="$(command -v locust)"
  else
    LAST_ERROR="Locust is not installed. Run: python3 -m venv ~/.venvs/round-batman-load && ~/.venvs/round-batman-load/bin/pip install -r $ROOT/load_test/requirements.txt"
    return 1
  fi
}

run_locust() {
  local runtime host tournament_type mode users spawn_rate duration team_count csv_prefix
  local -a args
  choose_runtime || return 1
  runtime="$REPLY"
  read_value "API base URL" "http://localhost:${API_PORT}" || return 1
  host="$REPLY"
  menu_select "Tournament format for the Locust scenario" \
    ROUND_ROBIN "Pure round robin" \
    HYBRID "Round robin + knockout (hybrid)" || return 1
  tournament_type="$SELECTED"
  menu_select "Locust mode" \
    interactive "Interactive Locust Web UI" \
    headless "Headless load run" || return 1
  mode="$SELECTED"
  locust_executable || return 1
  args=("$REPLY" -f "$ROOT/load_test/locustfile.py" --host "$host" --tournament-type "$tournament_type")

  if [[ "$mode" == interactive ]]; then
    say "Locust Web UI: http://localhost:8089 (Ctrl+C in this terminal to stop)." "$C_GREEN"
  else
    while true; do
      read_value "Users" "5" || return 1
      users="$REPLY"
      [[ "$users" =~ ^[0-9]+$ ]] && (( users > 0 )) && break
      say "Users must be a positive whole number." "$C_RED"
    done
    while true; do
      read_value "Spawn rate (users/second)" "1" || return 1
      spawn_rate="$REPLY"
      if [[ "$spawn_rate" =~ ^[0-9]+([.][0-9]+)?$ ]] && awk "BEGIN { exit !($spawn_rate > 0) }"; then
        break
      fi
      say "Spawn rate must be a positive number." "$C_RED"
    done
    read_value "Run time (e.g. 2m, 30s)" "2m" || return 1
    duration="$REPLY"
    while true; do
      read_value "Teams per tournament (2-32)" "8" || return 1
      team_count="$REPLY"
      [[ "$team_count" =~ ^[0-9]+$ ]] && (( team_count >= 2 && team_count <= 32 )) && break
      say "Team count must be between 2 and 32." "$C_RED"
    done
    args+=(--headless --users "$users" --spawn-rate "$spawn_rate" --run-time "$duration" --teams-per-tournament "$team_count")
    read_value "Optional CSV/HTML output prefix (leave blank to skip)" "" || return 1
    csv_prefix="$REPLY"
    if [[ -n "$csv_prefix" ]]; then
      args+=(--csv "$csv_prefix" --html "${csv_prefix}.html")
    fi
  fi
  say "Target ($runtime): $host | Format: $tournament_type" "$C_CYAN"
  "${args[@]}" || {
    LAST_ERROR="Locust exited with an error."
    return 1
  }
}

app_action() {
  local action="$1" runtime components
  choose_runtime || return 1
  runtime="$REPLY"
  choose_components || return 1
  components="$REPLY"
  if [[ "$runtime" == kind ]]; then
    if [[ "$action" == start ]]; then start_kind "$components"; else stop_kind "$components"; fi
  else
    if [[ "$action" == start ]]; then start_compose "$components"; else stop_compose "$components"; fi
  fi
}

run_action() {
  local status
  LAST_ERROR=""
  if "$@"; then
    return 0
  else
    status=$?
  fi
  if [[ -z "$LAST_ERROR" ]]; then LAST_ERROR="Action failed (exit $status)."; fi
  if command -v whiptail >/dev/null 2>&1 && [[ -t 0 && -t 1 ]]; then
    whiptail_ui --title 'ROUND-BATMAN — Action failed' --msgbox "$LAST_ERROR" 10 76 || true
  else
    say "$LAST_ERROR" "$C_RED"
  fi
}

main() {
  local choice runtime
  cd "$ROOT" || exit 1
  while true; do
    show_banner
    if ! menu_select "What would you like to do?" \
      start "Start application" \
      stop "Stop application" \
      status "Show status" \
      ui-start "Start Web UI" \
      ui-stop "Stop Web UI" \
      recent "Show recent matches (SQL preview)" \
      locust "Run Locust" \
      exit "Exit"; then
      say "Cancelled." "$C_YELLOW"
      continue
    fi
    choice="$SELECTED"
    case "$choice" in
      start) run_action app_action start ;;
      stop) run_action app_action stop ;;
      status)
        if choose_runtime; then
          runtime="$REPLY"
          run_action show_status "$runtime"
        fi
        ;;
      ui-start) run_action start_ui ;;
      ui-stop) run_action stop_ui ;;
      recent) run_action show_recent_matches ;;
      locust) run_action run_locust ;;
      exit) return 0 ;;
    esac
  done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
