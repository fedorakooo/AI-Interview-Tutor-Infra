#!/usr/bin/env bash
set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
base="$tmp/path with spaces"
infra="$base/Infra"
backend="$base/AI-Interview-Tutor"
frontend="$base/AI-Interview-Tutor-Frontend"
mkdir -p "$infra" "$backend" "$frontend/node_modules/.bin" "$tmp/bin"
cp -r scripts Makefile compose.yaml "$infra"
touch "$infra/.env" "$backend"/{.env,docker-compose.yaml,docker-compose.prod.yaml}
touch "$frontend/package.json" "$frontend/node_modules/.bin/next"
for PYTHON in python3 python; do
    if "$PYTHON" -c '' >/dev/null 2>&1; then break; fi
done
export PYTHON=$(command -v "$PYTHON")
export PATH="$tmp/bin:$PATH" TRACE="$tmp/trace" STACK_TIMEOUT=60
unset BACKEND_DIR FRONTEND_DIR COMPOSE_PROJECT_NAME GATEWAY_HTTP_PORT FRONTEND_PORT
cat > "$tmp/bin/python3" <<'PYTHON'
#!/bin/bash
[[ -z ${NO_PYTHON3:-} ]] || exit 49
if [[ $2 == "import socket"* && -z ${REAL_PORTS:-} ]]; then
    [[ -z ${BUSY:-} ]]
else
    exec "$PYTHON" "$@"
fi
PYTHON
cat > "$tmp/bin/docker" <<'DOCKER'
#!/bin/bash
echo "$*" >> "$TRACE"
case " $* " in
    *" version "*) echo "${VERSION:-v2.24.4}" ;;
    *" config --format json "*) echo '{"services":{"nginx":{"ports":[{"published":"'${GATEWAY_HTTP_PORT:-8080}'"}]},"platform-core":{"environment":{"PRIVATE_KEY":"sensitive","PUBLIC_KEY":"test","CORS_ALLOWED_ORIGINS":"[\"http://localhost:3000\",\"http://localhost:3100\"]","OPENAI_API_KEY":"test","INTERNAL_SERVICE_TOKEN":"test"}},"analyze-service":{"environment":{"LLM_PROVIDER":"openai","ANALYZE_LLM_FALLBACK_MODELS":"'${FALLBACK:-}'"}}}}' ;;
    *" ps -q "*) case "${!#}" in postgres|redis|rabbitmq|localstack|platform-core|interview-service) echo "${!#}" ;; *) exit 1 ;; esac ;;
    *" inspect "*) echo "${HEALTH:-healthy}" ;;
esac
DOCKER
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
case "${!#}" in
    */api/v1/user/me/) echo "${STATUS:-401}" ;;
    *) echo 200 ;;
esac
CURL
echo -e '#!/bin/bash\necho npm "$@" "$NEXT_PUBLIC_APP_URL" "$NEXT_PUBLIC_API_BASE_URL" "$NEXT_PUBLIC_WS_BASE_URL" >> "$TRACE"' > "$tmp/bin/npm"
echo '#!/bin/bash' > "$tmp/bin/node"
chmod +x "$tmp/bin/"*
cd "$infra"
reject() {
    if "$@" > "$tmp/output" 2>&1; then echo "Unexpected success: $*"; exit 1; fi
    grep -q ERROR "$tmp/output"
}
reject scripts/stack.sh unknown
BUSY=1 reject scripts/stack.sh up
BACKEND_DIR="$tmp/missing" reject scripts/stack.sh check
FALLBACK=google:example reject scripts/stack.sh check
VERSION=2.24.3 reject scripts/stack.sh check
mkdir "$backend-Backend"
reject scripts/stack.sh check
BACKEND_DIR="$backend" make check > "$tmp/output"
if grep -q sensitive "$tmp/output"; then exit 1; fi
rmdir "$backend-Backend"
mv "$backend/.env" "$backend/backup"
reject scripts/stack.sh up
mv "$backend/backup" "$backend/.env"
make up
make up
make dev
make smoke
STACK_TIMEOUT=1 HEALTH=unhealthy reject scripts/stack.sh smoke
STACK_TIMEOUT=1 STATUS=502 reject scripts/stack.sh smoke
make down
grep -Fxq 'npm run dev -- --port 3000 http://localhost:3000 http://127.0.0.1:8080 ws://127.0.0.1:8080' "$TRACE"
grep -q -- '--project-name interview-tutor-infra .* down$' "$TRACE"

# A second stack never touches the first one.
(
    export COMPOSE_PROJECT_NAME=second GATEWAY_HTTP_PORT=8180 FRONTEND_PORT=3100
    : > "$TRACE"
    make dev
    make down
    grep -Fxq 'npm run dev -- --port 3100 http://localhost:3100 http://127.0.0.1:8180 ws://127.0.0.1:8180' "$TRACE"
    grep -q -- '--project-name second .* down$' "$TRACE"
    if grep interview-tutor-infra "$TRACE"; then exit 1; fi
)
FRONTEND_PORT=8080 reject scripts/stack.sh dev
FRONTEND_PORT=3x reject scripts/stack.sh dev
FRONTEND_PORT=3200 reject scripts/stack.sh dev
grep -q 'Add http://localhost:3200 to CORS_ALLOWED_ORIGINS' "$tmp/output"

# Without a usable python3 the script takes python.
cp "$tmp/bin/python3" "$tmp/bin/python"
sed -i '/NO_PYTHON3/d' "$tmp/bin/python"
NO_PYTHON3=1 make check

# A program that listens on all addresses keeps the port busy, also on Windows.
# It ends with its file: a signal would not reach a Python that a launcher has started.
"$PYTHON" - "$tmp/port" <<'LISTENER' &
import os, socket, sys, time
with socket.create_server(("0.0.0.0", 0)) as server:
    with open(sys.argv[1], "w") as file:
        file.write(str(server.getsockname()[1]))
    while os.path.exists(sys.argv[1]):
        time.sleep(0.1)
LISTENER
trap 'rm -f "$tmp/port"; wait; rm -rf "$tmp"' EXIT
for _ in {1..100}; do
    [[ ! -s $tmp/port ]] || break
    sleep 0.1
done
REAL_PORTS=1 GATEWAY_HTTP_PORT=$(<"$tmp/port") reject scripts/stack.sh check
grep -q 'is unavailable' "$tmp/output"
echo 'Stack tests passed'
