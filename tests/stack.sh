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
cp frontend.env.example "$frontend/.env.local"
touch "$frontend/package.json" "$frontend/node_modules/.bin/next"
export PYTHON=$(command -v python3)
export PATH="$tmp/bin:$PATH" TRACE="$tmp/trace" STACK_TIMEOUT=1
unset BACKEND_DIR FRONTEND_DIR
cat > "$tmp/bin/python3" <<'PYTHON'
#!/bin/bash
if [[ $2 == "import socket"* ]]; then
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
    *" config --format json "*) echo '{"services":{"nginx":{"ports":[{"published":"8080"}]},"platform-core":{"environment":{"PRIVATE_KEY":"sensitive","PUBLIC_KEY":"test","OPENAI_API_KEY":"test","INTERNAL_SERVICE_TOKEN":"test"}},"analyze-service":{"environment":{"LLM_PROVIDER":"openai","ANALYZE_LLM_FALLBACK_MODELS":"'${FALLBACK:-}'"}}}}' ;;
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
echo -e '#!/bin/bash\necho npm "$@" >> "$TRACE"' > "$tmp/bin/npm"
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
HEALTH=unhealthy reject scripts/stack.sh smoke
STATUS=502 reject scripts/stack.sh smoke
make down
grep -q 'npm run dev' "$TRACE"
grep -q ' down$' "$TRACE"
if grep -E 'prune|--volumes|down -v' "$TRACE"; then exit 1; fi
echo 'Stack tests passed'
