# The web application of the open Frontend repository. The context is a commit of it, see build.sh.
FROM node:24-alpine AS build
WORKDIR /app
ENV NEXT_TELEMETRY_DISABLED=1
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
# Next.js writes the addresses into the scripts. These ones do not exist: the start of the container replaces them, so
# one image serves every installation.
ENV NEXT_PUBLIC_APP_URL=https://app.placeholder.invalid \
    NEXT_PUBLIC_API_BASE_URL=https://api.placeholder.invalid \
    NEXT_PUBLIC_WS_BASE_URL=wss://ws.placeholder.invalid
RUN npm run build && npm prune --omit=dev && rm -rf .next/cache

FROM node:24-alpine
WORKDIR /app
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1
COPY --from=build /app/package.json /app/next.config.ts ./
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/public ./public
COPY --from=build --chown=node:node /app/.next ./.next
COPY --chmod=755 <<'SCRIPT' /usr/local/bin/start-web
#!/bin/sh
set -eu
origin="${PUBLIC_URL:?}" internal="${INTERNAL_API_URL:?}"
for url in "$origin" "$internal"; do
  if ! echo "$url" | grep -Eq '^https?://[A-Za-z0-9.-]+(:[0-9]+)?$'; then
    echo "PUBLIC_URL and INTERNAL_API_URL are addresses without a path, for example https://interview.example.com" >&2
    exit 1
  fi
done
replace() {
  { grep -rlF "$1" "$3" || true; } | xargs -r sed -i "s#$1#$2#g"
}
# The server reaches the API inside the Docker network, and the browser reaches it through the gateway.
replace https://api.placeholder.invalid "$internal" .next/server
replace https://api.placeholder.invalid "$origin" .next/static
replace https://app.placeholder.invalid "$origin" .next
replace wss://ws.placeholder.invalid "ws${origin#http}" .next
exec node_modules/.bin/next start
SCRIPT
USER node
EXPOSE 3000
CMD ["start-web"]
