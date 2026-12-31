# AI Interview Tutor Infra

For deployment on your own server, follow the [self-hosted edition](self-hosted/README.md). The commands below run the backend behind Nginx with a local Next.js development server.

## Requirements

Install Bash, Make, Python 3, curl, OpenSSL, Docker and Docker Compose 2.24.4 or newer. For the UI, install Node.js and npm as described in the [frontend README](https://github.com/fedorakooo/AI-Interview-Tutor-Frontend#readme).

On Windows, run all commands in Git Bash, which brings Bash, curl and OpenSSL. Without Make, replace `make <target>` with `bash scripts/stack.sh <target>`.

## Clone the repositories

See the [project map](CLAUDE.md) and [naming and structure rules](AGENTS.md#naming-and-structure).

Clone [Backend](https://github.com/fedorakooo/AI-Interview-Tutor-Backend), [Frontend](https://github.com/fedorakooo/AI-Interview-Tutor-Frontend) and Infra as siblings. Backend may be named `AI-Interview-Tutor` or `AI-Interview-Tutor-Backend`. Export `BACKEND_DIR` if both exist. Set `BACKEND_DIR` and `FRONTEND_DIR` to absolute paths for other layouts.

## Configuration

1. In Backend, create `.env`, a key pair for the sign-in tokens and a token for the internal routes. The last value of a name counts, so run this once.

   ```bash
   test -f .env || cp .env.example .env
   private_key="$(openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072)"
   cat >> .env <<SETTINGS

   PRIVATE_KEY="$private_key"
   PUBLIC_KEY="$(openssl pkey -pubout <<< "$private_key")"
   ASSESSMENT_INTERNAL_SERVICE_TOKEN=$(openssl rand -hex 32)
   SETTINGS
   ```

2. In the same file, set the API key of the AI provider. The template uses OpenAI for everything. For another provider change `LLM_PROVIDER`, its `*_LLM__MODEL` and all variables that end with `_MODELS`.
3. Set `EMAIL_PROVIDER` and the `SMTP_*` or `SES_*` values. New accounts confirm their address by email, and **without that no interview starts**.
4. Keep the database passwords of the template for local work. They take effect when the database volume is created. An older `.env` also needs the addresses from [backend.env.example](backend.env.example).
5. In Infra, run `test -f .env || cp .env.example .env`. The gateway defaults to `127.0.0.1:8080`.
6. In Frontend, run `npm ci`. `make dev` passes the addresses of the gateway and the UI to Next.js. Only `npm run dev` without this repository needs [frontend.env.example](frontend.env.example) in `.env.local`.

## Start

Run these commands in Infra.

```bash
make check
make dev
```

The first start builds the images, which takes a while and several gigabytes.

Open [localhost:3000](http://localhost:3000). Use `make up` for the backend and gateway alone. Use `make help` to list commands.

## Verify

`make smoke` checks container health, Nginx syntax, gateway health and the unauthenticated profile route. It sends no model requests. Use `make test` for isolated script tests without running containers.

`make test-gateway` starts the nginx image with the configuration of the development stack and of the self-hosted edition, each in a network of its own without host ports. It writes the internal addresses in many ways and checks that none reaches an internal route, and that every public route in the OpenAPI snapshots of the Backend reaches its service. It also sends secrets in links and headers, also to dead services, and checks that the log of the gateway has none of them. It finds the Backend like the other commands, or through `BACKEND_DIR`.

See [gateway routes](gateway/snippets/gateway-locations.conf) for public endpoints. Internal service APIs stay private. Next.js handles same-origin authentication. Preserve request bodies unchanged for signed payment webhooks under `/api/v1/billing/`. Nginx allows 11 MB to accommodate a 10 MB CV plus form fields. Larger requests return `FILE_TOO_LARGE`.

## Run a second stack

These variables start another stack next to the first one, with containers and volumes of its own. Give the same values to every command, also to `make down`.

| Variable | Default |
| --- | --- |
| `COMPOSE_PROJECT_NAME` | `interview-tutor-infra` |
| `GATEWAY_HTTP_PORT` | The value in `.env`, 8080 |
| `FRONTEND_PORT` | 3000 |

```bash
export COMPOSE_PROJECT_NAME=second GATEWAY_HTTP_PORT=8180 FRONTEND_PORT=3100
make dev
```

`CORS_ALLOWED_ORIGINS` of the Backend must contain `http://localhost:3100`, and the links in the emails follow its `FRONTEND_*_URL` values. For two UIs from one Frontend folder, also set `NEXT_DIST_DIR`.

## Stop

Press Ctrl+C to stop the frontend. Run `make down` to stop the backend and gateway. Named volumes are retained.

## Troubleshooting

- Use `make ps` to identify failed services and `make logs` to follow their output. Redact sensitive details before sharing logs.
- The gateway writes no error messages about requests, because they would contain the tokens of links. Look for `502` and `504` in its access log: `upstream` is the address of the service, and `uct=-` means that it did not accept the connection. After several attempts the last value of each list counts. A bare `500` for an upload, or a large answer that ends early, usually means that nginx cannot write its temporary files, so check the disk. When `accepts` is greater than `handled` in `/nginx_status`, nginx has run out of connections and drops new ones without a line in the log.
- For slow startup, run `STACK_TIMEOUT=240 make dev`. Readiness checks default to 120 seconds.
- If a port is busy, stop the conflicting instance yourself or choose another `GATEWAY_HTTP_PORT` or `FRONTEND_PORT`, as for [a second stack](#run-a-second-stack).
- A variable of your shell wins over the same name in `.env`, for example an `OPENAI_API_KEY` of another project.

## License

[Apache License 2.0](LICENSE).
