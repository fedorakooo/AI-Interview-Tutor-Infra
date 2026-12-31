# AI Interview Tutor Infra

@AGENTS.md

## Project map

See [naming and structure](AGENTS.md#naming-and-structure) for code conventions.

### Configuration and scripts

| Path | Purpose |
| --- | --- |
| `compose.yaml` | Development gateway on top of the Backend Compose file |
| `scripts/stack.sh` | Implementation of the `make` targets |
| `gateway/nginx.conf` | Global Nginx settings and log format |
| `gateway/conf.d/default.conf` | Server of the development gateway |
| `gateway/snippets/gateway-locations.conf` | Public routes, shared by both editions |
| `gateway/snippets/upstreams.conf` | Addresses of the Backend services |
| `gateway/snippets/proxy-params.conf`, `security-headers.conf` | Shared proxy settings and headers |
| `backend.env.example`, `frontend.env.example` | Values to merge into the settings of the other repositories |
| `self-hosted/build.sh` | Builds the images of one version |
| `self-hosted/configure.sh` | Writes `.env` with new passwords and keys |
| `self-hosted/stack.sh` | Docker Compose and the operation scripts of the Backend for an installation |
| `self-hosted/compose.yaml` | Services of the installation |
| `self-hosted/create_bucket.py` | Creates the bucket for the CV files |
| `self-hosted/gateway` | Nginx configuration of the installation |
| `self-hosted/web/Dockerfile` | Image of the web application, built from a Frontend commit |
| `tests/stack.sh` | Script tests without running containers |
| `tests/gateway.sh` | Routes and logs of both gateways in real Nginx containers |
| `tests/gateway/probe.py` | Upstreams and client of the gateway test |

## Related repositories

Backend and Frontend are siblings of this checkout. `BACKEND_DIR` and `FRONTEND_DIR` select other locations.
