#!/usr/bin/env bash
# Writes .env with new random passwords and keys. It never changes a file that exists.
#
# Usage: ./configure.sh <address> <version> [--project <name>] [--from <old settings>]
# The address is what people open in the browser: https://interview.example.com, or http://localhost:8080 for a trial.
# --project names the Compose project, which owns the volumes with the data. The default is ai-interview-tutor.
# --from takes the passwords, keys and AI settings over from the settings file of an older installation.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
address="${1:-}" version="${2:-}" project=ai-interview-tutor old=""
usage() {
  echo "Usage: $0 <address> <version> [--project <name>] [--from <old settings>]" >&2
  exit 2
}
shift $(($# < 2 ? $# : 2))
while (($#)); do
  case "$1" in
    --project) project="${2:-}" ;;
    --from) old="${2:-}"; [[ -f "$old" ]] || { echo "There is no file $old" >&2; exit 2; } ;;
    *) usage ;;
  esac
  [[ -n "${2:-}" ]] || usage
  shift 2
done
[[ "$project" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || { echo "A project name has small letters, digits, - and _" >&2; exit 2; }
if ! [[ "$address" =~ ^(https://[A-Za-z0-9.-]+(:[0-9]+)?|http://(localhost|127\.0\.0\.1)(:[0-9]+)?)$ && -n "$version" ]]; then
  echo "The address has no path. Only localhost works without https, because browsers keep the session cookie safe." >&2
  usage
fi
[[ ! -e "$here/.env" ]] || { echo "$here/.env exists already. Its passwords belong to your data, so it stays." >&2; exit 1; }
command -v openssl > /dev/null || { echo "Install openssl first" >&2; exit 1; }

port=8080
if [[ "$address" =~ ^http://.*:([0-9]+)$ ]]; then port="${BASH_REMATCH[1]}"; elif [[ "$address" == http://* ]]; then port=80; fi
random() { openssl rand -hex 32; }
private_key="$(openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 2> /dev/null)"
public_key="$(openssl pkey -pubout <<< "$private_key")"
[[ "$private_key" == *BEGIN* && "$public_key" == *BEGIN* ]]

umask 077
# The file appears only when it is complete.
trap 'rm -f "$here/.env.part"' EXIT
cat > "$here/.env.part" <<SETTINGS
# ---- Fill in ----

# Your key of the AI provider. OPENAI_BASE_URL leads to any server with the same API, also one of your own.
OPENAI_API_KEY=
OPENAI_BASE_URL=
OPENROUTER_API_KEY=
GOOGLE_API_KEY=
# "deny" keeps your data away from the OpenRouter providers that store it or train on it. ZDR=true is stricter.
OPENROUTER_DATA_COLLECTION=deny
OPENROUTER_ZDR=false
# provider:model with openai, openrouter or google; fallback models follow after a comma
AI_MODELS=openai:gpt-4o-mini
# The same choice for the analysis of CVs
LLM_PROVIDER=openai
OPENAI_LLM__MODEL=gpt-4o-mini
OPENROUTER_LLM__MODEL=openai/gpt-4o-mini
GOOGLE_LLM__MODEL=gemini-2.0-flash

# Your mail server. SMTP_SECURITY is starttls (port 587), tls (port 465) or none (port 25, no password).
EMAIL_PROVIDER=smtp
SMTP_HOST=
SMTP_PORT=
SMTP_SECURITY=starttls
SMTP_USER=
SMTP_PASSWORD=
SMTP_SENDER_EMAIL=

# ---- This installation ----

APP_VERSION=$version
PUBLIC_URL=$address
GATEWAY_HTTP_PORT=$port
COMPOSE_PROJECT_NAME=$project
# Remove "storage" to use an S3 storage of your own, and set S3_* below.
COMPOSE_PROFILES=storage
# One organization, and the usage is counted but not limited.
SINGLE_ORGANIZATION=true
ENVIRONMENT=production
DEBUG=false

CORS_ALLOWED_ORIGINS='["$address"]'
FRONTEND_RESET_PASSWORD_URL=$address/reset-password
FRONTEND_VERIFY_EMAIL_URL=$address/verify-email
FRONTEND_WORKSPACE_INVITATION_URL=$address/workspace-invitation
FRONTEND_WORKSPACE_PLAN_URL=$address/workspace-plan
FRONTEND_INTERVIEW_REPORT_URL=$address/interview-report
FRONTEND_SIGN_IN_URL=$address/login

INTERVIEW_EVALUATOR_MODELS=\${AI_MODELS}
INTERVIEW_INTERVIEWER_MODELS=\${AI_MODELS}
INTERVIEW_HINT_MODELS=\${AI_MODELS}
REPORT_MODELS=\${AI_MODELS}
QUIZ_MODELS=\${AI_MODELS}
TRAINING_DRAFT_MODELS=\${AI_MODELS}
LEARNING_MATCH_MODELS=\${AI_MODELS}

S3_ENDPOINT_URL=http://storage:8333
S3_BUCKET_NAME=cv-uploads
S3_REGION_NAME=us-east-1

# ---- Secrets. Keep a copy of this file: a backup of the data is useless without it. ----

POSTGRES_USER=postgres
POSTGRES_NAME=user_management
POSTGRES_PASSWORD=$(random)
POSTGRES_MIGRATOR_PASSWORD=$(random)
POSTGRES_CORE_APP_PASSWORD=$(random)
POSTGRES_CORE_SERVICE_PASSWORD=$(random)
POSTGRES_INTERVIEW_APP_PASSWORD=$(random)
POSTGRES_NOTIFICATION_APP_PASSWORD=$(random)
REDIS_USER=app
REDIS_PASSWORD=$(random)
REDIS_USER_PASSWORD=$(random)
RABBITMQ_USER=app
RABBITMQ_PASSWORD=$(random)
S3_ACCESS_KEY=$(openssl rand -hex 10)
S3_SECRET_ACCESS_KEY=$(random)
ASSESSMENT_INTERNAL_SERVICE_TOKEN=$(random)
PUBLIC_KEY="$public_key"
PRIVATE_KEY="$private_key"
SETTINGS

if [[ -n "$old" ]]; then
  {
    printf '\n# ---- From the older installation. The last value of a name counts. ----\n\n'
    # RabbitMQ keeps the user of its first start, and the older Compose file had this one without a setting.
    printf 'RABBITMQ_USER=guest\nRABBITMQ_PASSWORD=guest\n'
    # A value in quotes can have several lines, like the keys.
    tr -d '\r' < "$old" | awk '
      quote != "" { print; if (index($0, quote)) quote = ""; next }
      /^(POSTGRES_(USER|NAME|PASSWORD|[A-Z_]+_PASSWORD)|REDIS_(USER|PASSWORD|USER_PASSWORD)|RABBITMQ_(USER|PASSWORD)|PUBLIC_KEY|PRIVATE_KEY|(OPENAI|OPENROUTER|GOOGLE)_(API_KEY|BASE_URL|LLM__MODEL)|LLM_PROVIDER|OPENROUTER_(DATA_COLLECTION|ZDR))=./ {
        print
        value = substr($0, index($0, "=") + 1); first = substr(value, 1, 1)
        if ((first == "\"" || first == "\047") && index(substr(value, 2), first) == 0) quote = first
      }'
  } >> "$here/.env.part"
fi
mv "$here/.env.part" "$here/.env"
echo "Wrote $here/.env. Fill in the AI provider and the mail server at its beginning."
if [[ -n "$old" ]]; then echo "The passwords of the older installation are at the end, because its data needs them."; fi
