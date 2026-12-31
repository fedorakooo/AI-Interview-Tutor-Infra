#!/usr/bin/env bash
set -euo pipefail

fail() { echo "[ERROR] $*" >&2; exit 1; }
require() { command -v "$1" >/dev/null || fail "Install $1."; }
require_file() { [[ -f $1 ]] || fail "Missing $1. See README.md for setup."; }

command_name=${1:-help}
case "$command_name" in
    help|-h|--help)
        cat <<'HELP'
make setup/check  Validate local Docker configuration and required credentials
make up           Start backend and gateway, then verify readiness
make dev          Run up and start Next.js in the foreground
make ps/logs      Show status or follow container logs
make smoke        Verify running services and gateway routes
make down         Stop the stack and retain volumes
make test         Run isolated script tests
make test-gateway Test the routes of both Nginx configurations in Docker

COMPOSE_PROJECT_NAME, GATEWAY_HTTP_PORT and FRONTEND_PORT start a second stack next to another one.
HELP
        exit 0 ;;
    check|up|dev|ps|smoke|logs|down) ;;
    *) fail "Unknown command. Run make help." ;;
esac
project=${COMPOSE_PROJECT_NAME:-interview-tutor-infra}
frontend_port=${FRONTEND_PORT:-3000}
[[ $frontend_port =~ ^[1-9][0-9]*$ ]] || fail "FRONTEND_PORT must be a port number."
frontend=http://localhost:$frontend_port
export INFRA_DIR
INFRA_DIR=$(cd "$(dirname "$0")/.." && pwd)
cd "$INFRA_DIR"
if [[ -z ${BACKEND_DIR:-} ]]; then
    BACKEND_DIR=../AI-Interview-Tutor
    if [[ -d ../AI-Interview-Tutor-Backend ]]; then
        [[ ! -d $BACKEND_DIR ]] || fail "Two backend checkouts found. Set BACKEND_DIR."
        BACKEND_DIR=../AI-Interview-Tutor-Backend
    fi
fi
FRONTEND_DIR=${FRONTEND_DIR:-../AI-Interview-Tutor-Frontend}
for path in .env compose.yaml "$BACKEND_DIR"/{.env,docker-compose.yaml,docker-compose.prod.yaml}; do
    require_file "$path"
done

require docker
docker info >/dev/null 2>&1 || fail "Start the Docker daemon."
version=$(docker compose version --short) || fail "Install Docker Compose."
[[ $version =~ ^v?([0-9]+)\.([0-9]+)\.([0-9]+) ]] || fail "Unknown Compose version."
(( BASH_REMATCH[1] > 2 || (BASH_REMATCH[1] == 2 && (BASH_REMATCH[2] > 24 ||
    (BASH_REMATCH[2] == 24 && BASH_REMATCH[3] >= 4))) )) || fail "Docker Compose 2.24.4+ required."

compose() {
    docker compose --project-name "$project" \
        --env-file "$BACKEND_DIR/.env" --env-file "$INFRA_DIR/.env" \
        -f "$BACKEND_DIR/docker-compose.yaml" -f "$BACKEND_DIR/docker-compose.prod.yaml" \
        -f "$INFRA_DIR/compose.yaml" "$@"
}

case "$command_name" in
    down|ps) compose "$command_name"; exit ;;
    logs) compose logs --follow; exit ;;
esac
# On Windows the command python3 can be a link to the Microsoft Store that only prints a message.
find_python() {
    local candidate
    for candidate in python3 python; do
        if "$candidate" -c 'import sys; sys.exit(sys.version_info < (3,))' >/dev/null 2>&1; then
            echo "$candidate"
            return
        fi
    done
    fail "Install Python 3."
}
python=$(find_python)
require curl
compose config --quiet 2>/dev/null || fail "Invalid Compose configuration. Check .env files and database passwords."
# Read the resolved configuration through a pipe. Never source dotenv files or print credentials.
gateway_port=$(compose config --format json 2>/dev/null | "$python" -c '
import json, sys
try:
    services = json.load(sys.stdin)["services"]
except ValueError:
    sys.exit(1)
env = services["platform-core"]["environment"]
for key in ("PUBLIC_KEY", "PRIVATE_KEY", "INTERNAL_SERVICE_TOKEN"):
    if not (env.get(key) or "").strip():
        name = "ASSESSMENT_INTERNAL_SERVICE_TOKEN" if key == "INTERNAL_SERVICE_TOKEN" else key
        sys.exit(f"Set {name} in backend .env")
providers = {services["analyze-service"]["environment"].get("LLM_PROVIDER") or "openai"}
for service in services.values():
    for key, value in service.get("environment", {}).items():
        if not key.endswith("_MODELS") or not value:
            continue
        for model in value.split(","):
            model = model.strip()
            if model:
                providers.add(model.partition(":")[0])
for provider in providers:
    if provider == "openai-chat":
        provider = "openai"
    if provider not in {"openai", "openrouter", "google"}:
        sys.exit("Check provider names in backend .env")
    if not (env.get(provider.upper() + "_API_KEY") or "").strip():
        sys.exit(f"Missing API key for {provider} in backend .env")
origin = sys.argv[1]
if origin and origin not in json.loads(env.get("CORS_ALLOWED_ORIGINS") or "[\"http://localhost:3000\"]"):
    sys.exit(f"Add {origin} to CORS_ALLOWED_ORIGINS in backend .env")
print(int(services["nginx"]["ports"][0]["published"]))
' "$([[ $command_name != dev ]] || echo "$frontend")") || fail "Check backend settings and gateway port."
gateway=http://127.0.0.1:$gateway_port
timeout=${STACK_TIMEOUT:-120}
[[ $timeout =~ ^[1-9][0-9]*$ ]] || fail "STACK_TIMEOUT must be a positive number of seconds."

require_free_port() {
    # Windows lets a second program bind a port that another one uses on all addresses, so ask for an answer too.
    "$python" -c 'import socket, sys
port = int(sys.argv[1])
for host in ("127.0.0.1", "::1"):
    try:
        socket.create_connection((host, port), 1).close()
    except OSError:
        continue
    sys.exit(1)
with socket.socket() as sock:
    sock.bind(("127.0.0.1", port))' "$1" 2>/dev/null || fail "Port $1 is unavailable."
}

if [[ $command_name == dev ]]; then
    require node
    require npm
    require_file "$FRONTEND_DIR/package.json"
    require_file "$FRONTEND_DIR/node_modules/.bin/next"
    [[ $gateway_port != "$frontend_port" ]] || fail "Gateway and frontend both use port $gateway_port."
    require_free_port "$frontend_port"
fi
if [[ $command_name != smoke ]]; then
    current=$(compose port nginx 80 2>/dev/null || true)
    [[ $current == "127.0.0.1:$gateway_port" ]] || require_free_port "$gateway_port"
    echo "Configuration validated."
    [[ $command_name != check ]] || exit 0
    compose up --build -d
fi

wait_for() {
    local label=$1
    shift
    until "$@"; do
        (( SECONDS < deadline )) || fail "$label not ready within ${timeout}s. Run make ps and inspect logs."
        sleep 1
    done
}
is_healthy() {
    local id
    id=$(compose ps -q "$1") && [[ -n $id ]] &&
        [[ $(docker inspect --format '{{.State.Health.Status}}' "$id") == healthy ]]
}
has_http_status() {
    [[ $(curl -s --max-time 3 -o /dev/null -w '%{http_code}' "$1") == "$2" ]]
}

deadline=$((SECONDS + timeout))
for service in postgres redis rabbitmq localstack platform-core interview-service; do
    wait_for "$service" is_healthy "$service"
done
wait_for gateway has_http_status "$gateway/health" 200
compose exec -T nginx nginx -t
wait_for "Profile route" has_http_status "$gateway/api/v1/user/me/" 401
echo "Backend and gateway ready at $gateway"

[[ $command_name == dev ]] || exit 0
cd "$FRONTEND_DIR"
# Monitor readiness separately so Next.js keeps the terminal and handles Ctrl+C.
(
    deadline=$((SECONDS + timeout))
    while kill -0 "$$" 2>/dev/null; do
        if has_http_status "$frontend/" 200; then
            echo "Frontend ready at $frontend"
            exit 0
        fi
        (( SECONDS < deadline )) || fail "Frontend did not respond within ${timeout}s."
        sleep 1
    done
) &
# Next.js prefers these values to the ones of .env.local, so the addresses always match the ports above.
export NEXT_PUBLIC_APP_URL=$frontend NEXT_PUBLIC_API_BASE_URL=$gateway NEXT_PUBLIC_WS_BASE_URL=ws${gateway#http}
exec npm run dev -- --port "$frontend_port"
