#!/usr/bin/env bash
# Runs Docker Compose for this installation, or an operation script of the Backend.
#
# Usage: ./stack.sh <arguments of docker compose>     for example ./stack.sh up -d
#        ./stack.sh ops <script> [arguments]          for example ./stack.sh ops backup ~/copy.dump
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && { pwd -W 2>/dev/null || pwd; })"
settings="$here/.env"
[[ -f "$settings" ]] || { echo "There is no $settings. Run configure.sh first." >&2; exit 1; }

# A variable of the shell would silently win over the file, for example an API key of another project.
while IFS='=' read -r name _; do
  if [[ "$name" =~ ^[A-Z][A-Z0-9_]+$ ]]; then unset "$name"; fi
done < "$settings"

value() {
  sed -n "s/^$1=//p" "$settings" | tail -n 1 | tr -d "\r\"'"
}
export INFRA_DIR="${here%/*}"
COMPOSE_PROJECT_NAME="$(value COMPOSE_PROJECT_NAME)"
export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-ai-interview-tutor}"
backend="$(value BACKEND_DIR)"
backend="${backend:-$INFRA_DIR/../AI-Interview-Tutor-Backend}"
[[ -f "$backend/docker-compose.yaml" ]] || { echo "There is no Backend in $backend. Set BACKEND_DIR in .env." >&2; exit 1; }

if [[ "${1:-}" == ops ]]; then
  script="$backend/scripts/ops/${2:?name a script, for example backup}.sh"
  shift 2
  exec bash "$script" "$@"
fi
files=(--file "$backend/docker-compose.yaml" --file "$backend/docker-compose.prod.yaml" --file "$here/compose.yaml")
# Own changes, which an upgrade does not touch.
if [[ -f "$here/compose.override.yaml" ]]; then files+=(--file "$here/compose.override.yaml"); fi
exec docker compose --env-file "$settings" "${files[@]}" "$@"
