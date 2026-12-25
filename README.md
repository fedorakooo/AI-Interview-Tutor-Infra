# AI Interview Tutor Infra

For deployment on your own server, follow the [self-hosted edition](self-hosted/README.md). The commands below run the backend behind Nginx with a local Next.js development server.

## Requirements

Install Bash, Make, Python 3, curl, Docker and Docker Compose 2.24.4 or newer. For the UI, install Node.js and npm as described in the [frontend README](https://github.com/fedorakooo/AI-Interview-Tutor-Frontend#readme).

## Repository layout

Clone [Backend](https://github.com/fedorakooo/AI-Interview-Tutor-Backend), [Frontend](https://github.com/fedorakooo/AI-Interview-Tutor-Frontend) and Infra as siblings. Backend may be named `AI-Interview-Tutor` or `AI-Interview-Tutor-Backend`. Export `BACKEND_DIR` if both exist. Set `BACKEND_DIR` and `FRONTEND_DIR` to absolute paths for other layouts.

## Configuration

1. In Backend, create `.env` from `.env.example`. Configure database passwords, JWT keys, `ASSESSMENT_INTERNAL_SERVICE_TOKEN` and API keys for all selected models. Apply the CORS, sign-in and reset URL settings from [backend.env.example](backend.env.example).
2. In Infra, copy [.env.example](.env.example) to `.env` if missing. The gateway defaults to `127.0.0.1:8080`.
3. In Frontend, run `npm ci` and merge [frontend.env.example](frontend.env.example) into `.env.local`. Match both endpoint URLs to the gateway port. The UI runs on port 3000.

## Start

Run these commands in Infra.

```bash
make check
make dev
```

Open [localhost:3000](http://localhost:3000). Use `make up` for the backend and gateway alone. Use `make help` to list commands.

## Verify

`make smoke` checks container health, Nginx syntax, gateway health and the unauthenticated profile route. It sends no model requests. Use `make test` for isolated script tests without running containers.

See [gateway routes](gateway/snippets/gateway-locations.conf) for public endpoints. Internal service APIs stay private. Next.js handles same-origin authentication. Preserve request bodies unchanged for signed payment webhooks under `/api/v1/billing/`. Nginx allows 11 MB to accommodate a 10 MB CV plus form fields. Larger requests return `FILE_TOO_LARGE`.

## Stop

Press Ctrl+C to stop the frontend. Run `make down` to stop the backend and gateway. Named volumes are retained.

## Troubleshooting

- Use `make ps` to identify failed services and `make logs` to follow their output. Redact sensitive details before sharing logs.
- For slow startup, run `STACK_TIMEOUT=240 make dev`. Readiness checks default to 120 seconds.
- If a port is busy, stop the conflicting instance yourself or change the gateway port and both frontend endpoint URLs.

## License

[Apache License 2.0](LICENSE).
