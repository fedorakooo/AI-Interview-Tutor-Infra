# Repository instructions

## Development

- Follow [README.md](README.md) for checkout layout and local configuration.
- Run `make test` for isolated script tests and `make check` to validate the merged Compose configuration.
- Use `make up` for backend and gateway, `make dev` to include Next.js. Verify changes with `make smoke`, including `nginx -t`.
- Check [public routes](gateway/snippets/gateway-locations.conf) when changing upstreams. Keep internal APIs private. Run `make test-gateway` after every change of a gateway configuration.

## Safety and style

- Never print resolved Compose configuration, tokens or secrets. Redact logs.
- Use `make down` to retain volumes. Never prune, remove volumes or overwrite local environment files without explicit approval.
- Keep scripts self-explanatory. Omit file descriptions and comments that repeat commands. Preserve reasons for operational limits and security controls.

## Git

Use `<type>: <description>` without a scope, for example `fix: Start the local S3 emulator without certificate downloads`.
