#!/usr/bin/env bash
# Builds all images of one version from the open repositories. It publishes nothing.
#
# Usage: ./build.sh <version>
# BACKEND_DIR and FRONTEND_DIR name the checkouts, by default the folders next to this repository.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && { pwd -W 2>/dev/null || pwd; })"
repositories="${here%/*/*}"
backend="${BACKEND_DIR:-$repositories/AI-Interview-Tutor-Backend}"
frontend="${FRONTEND_DIR:-$repositories/AI-Interview-Tutor-Frontend}"
version="${1:?Usage: $0 <version>}"
image="${IMAGE_REGISTRY:-ai-interview-tutor}/web:$version"

bash "$backend/scripts/release/build_images.sh" "$version"

# The context is a commit and not the folder, so no local file and no .env gets into the image.
revision="$(git -C "$frontend" rev-parse HEAD)"
if git -C "$frontend" grep -qiE 'ai[-_]interview[-_](tutor[-_])?enterprise' "$revision" -- ':!*.md'; then
  echo "The sources of the web application name the paid edition" >&2
  exit 1
fi
context="$(mktemp -d)"
trap 'rm -rf "$context"' EXIT
git -C "$frontend" archive "$revision" | tar -xf - -C "$context"
docker build --file "$here/web/Dockerfile" --tag "$image" \
  --label "org.opencontainers.image.version=$version" \
  --label "org.opencontainers.image.revision=$revision" \
  --label "org.opencontainers.image.source=https://github.com/fedorakooo/AI-Interview-Tutor-Frontend" \
  "$context"
echo "Built $image"
