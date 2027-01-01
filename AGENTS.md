# Repository instructions

## Development

- Follow [README.md](README.md) for checkout layout and local configuration.
- Run `make test` for isolated script tests and `make check` to validate the merged Compose configuration.
- Use `make up` for backend and gateway, `make dev` to include Next.js. Verify changes with `make smoke`, including `nginx -t`.
- Check [public routes](gateway/snippets/gateway-locations.conf) when changing upstreams. Keep internal APIs private. Run `make test-gateway` after every change of a gateway configuration.

## Safety

- Never print resolved Compose configuration, tokens or secrets. Redact logs.
- Use `make down` to retain volumes. Never prune, remove volumes or overwrite local environment files without explicit approval.

## Naming and structure

- Choose unambiguous names that describe the domain. Prefer full words to abbreviations unless the short form is
  standard in context, such as HTTP or ID. Use verbs for actions and nouns for values, classes and constants.
- Give each function, method and class one responsibility. Split complex operations into focused steps and group
  related code by feature.
- Reuse logic that implements the same rule. Prefer the simplest solution that meets the requirement.
  Avoid wrappers and abstractions that only anticipate future use.
- When adding or moving a directory or entry point, update the [project map](CLAUDE.md) in the same change.
- Use snake_case for Bash functions and local variables. Reserve uppercase names for constants and environment settings.
  Follow PEP 8 in Python. Preserve Compose service names and external configuration keys.
- Reuse shell functions and Nginx snippets for shared behavior. Keep deployment-specific defaults in their own stack.

## Code style

- Write code, comments, names and commit messages in English. Other languages appear only in localized content and its tests.
- Keep behavior consistent with the name. Make side effects explicit.
- Return early. Handle the exceptional case first with `return`, `exit` or `continue`. Do not wrap the main path in
  `if`, and do not add `else` after a jump.
- Start a file with code. No file descriptions or header comments. Shebangs, tool directives, licences and notices
  of generated files are allowed.
- Print the usage of a script when its arguments are wrong. Explain it in a README, not in a comment.
- Skip comments that repeat commands and words without technical information. Preserve reasons for operational limits and security controls.

## Git

Use `<type>: <description>` without a scope, for example `fix: Start the local S3 emulator without certificate downloads`.
