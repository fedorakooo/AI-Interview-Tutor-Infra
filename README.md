# AI Interview Tutor Infra

Docker Compose and Nginx configuration for running the AI Interview Tutor backend behind a shared REST and WebSocket gateway. The web app runs separately from its own repository.

| Repository | Responsibility |
| --- | --- |
| [AI Interview Tutor Backend](https://github.com/fedorakooo/AI-Interview-Tutor-Backend) | Python services, Dockerfiles, data dependencies, tests, and standalone backend development |
| [AI Interview Tutor Frontend](https://github.com/fedorakooo/AI-Interview-Tutor-Frontend) | Next.js app, UI build, tests, and development server |

## Local integration

Use Docker Compose 2.24.4 or newer. Check out the backend's `dev` branch and check out the frontend separately. Run the following commands in this repository with Bash. Set `BACKEND_DIR` if your backend checkout differs from the default sibling path `../AI-Interview-Tutor-Backend`.

### Configure the environment

1. Set up the backend's `.env` from its `.env.example` and configure its JWT key pair and AI provider there. Replace the CORS and password-reset entries with the values from [backend.env.example](backend.env.example). The backend expects CORS origins as a JSON array.
2. Run `cp .env.example .env` here to configure the gateway port. The default is 8080.
3. Merge [frontend.env.example](frontend.env.example) into the frontend's `.env.local`. Start Next.js using the [frontend development instructions](https://github.com/fedorakooo/AI-Interview-Tutor-Frontend/blob/feat/frontend-readme/README.md#quick-start). If you change the gateway port, update both frontend endpoint URLs.

### Start the backend and gateway

```bash
export INFRA_DIR="$PWD"
BACKEND_DIR="${BACKEND_DIR:-../AI-Interview-Tutor-Backend}"

stack=(docker compose --project-name interview-tutor-infra
  --env-file "$BACKEND_DIR/.env" --env-file "$INFRA_DIR/.env"
  -f "$BACKEND_DIR/docker-compose.yaml"
  -f "$BACKEND_DIR/docker-compose.prod.yaml"
  -f "$INFRA_DIR/compose.yaml")

"${stack[@]}" config --quiet
"${stack[@]}" up --build -d
"${stack[@]}" ps
curl --fail http://127.0.0.1:8080/health
```

The backend's port-hiding overlay keeps its data services on the Docker network. Nginx publishes the gateway on loopback. Backend services continue to use their own Dockerfiles and environment file.

Open the UI at [localhost:3000](http://localhost:3000). The default API and WebSocket base URLs are `http://127.0.0.1:8080` and `ws://127.0.0.1:8080`.

### Gateway routes

| Path | Destination |
| --- | --- |
| `/health` | Nginx health response |
| `/api/v1/auth/`, `/api/v1/user/`, `/api/v1/users`, `/api/v1/workspaces`, `/api/v1/workspace-invitations/`, `/api/v1/orgs`, `/api/v1/billing/` | Platform Core |
| Vacancies, assessments, privacy, and admin operations | User Management |
| `/api/v1/interview/ws` | Interview WebSocket |

The gateway accepts request bodies of up to 11 MB, because a CV may have 10 MB. A larger body gets a JSON error with the code `FILE_TOO_LARGE`.

Internal service APIs are outside the gateway's public route list. The frontend keeps its same-origin Next.js authentication handlers. The current backend serves employer assessment attempts. The personal interview client uses a different WebSocket contract, and screens such as practice and personal session history require APIs beyond this stack.

To stop the integration stack from the same Bash session, run `"${stack[@]}" down`. Named data volumes are retained.

## License

[Apache License 2.0](LICENSE).
