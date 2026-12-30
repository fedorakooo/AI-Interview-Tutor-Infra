#!/usr/bin/env bash
# Sends requests through the real nginx image with the configuration of this repository.
# BACKEND_DIR names a Backend checkout. Its OpenAPI snapshots list the routes that must be public.
set -euo pipefail
# Git Bash would turn the paths inside the containers into Windows paths.
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'

cd "$(dirname "${BASH_SOURCE[0]}")/.."
root=$(pwd -W 2>/dev/null || pwd)
name=${GATEWAY_TEST_NAME:-ait-mvp-gateway-$$-$RANDOM}
nginx_image=$(sed -n 's/^ *image: *\(nginx:.*\)$/\1/p' compose.yaml)
python_image=python:3.12-slim
marker=secret-$$-$RANDOM

snapshots=()
for directory in "${BACKEND_DIR:-}" ../AI-Interview-Tutor-Backend ../AI-Interview-Tutor; do
    if [[ -n $directory && -d $directory/tests/e2e/snapshots ]]; then
        directory=$(cd "$directory/tests/e2e/snapshots" && { pwd -W 2>/dev/null || pwd; })
        snapshots=(--volume "$directory:/snapshots:ro")
        break
    fi
done
if [[ ${#snapshots[@]} == 0 ]]; then
    if [[ -n ${CI:-} || -n ${BACKEND_DIR:-} ]]; then
        echo "[ERROR] No OpenAPI snapshots of the Backend. Set BACKEND_DIR to a checkout." >&2
        exit 1
    fi
    echo "[SKIP] No Backend checkout: the public routes are not compared. Set BACKEND_DIR to one."
fi

cleanup() {
    docker rm --force --volumes "$name-nginx" "$name-probe" >/dev/null 2>&1 || true
    docker network rm "$name" >/dev/null 2>&1 || true
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# The probe puts secrets into addresses and headers. The log must not have them, but it must show what went wrong.
check_log() {
    local log leaks expected
    log=$(docker logs "$name-nginx" 2>&1)
    if leaks=$(grep -oE "$marker-[a-z-]+" <<< "$log"); then
        echo "[ERROR] The log of the gateway has secrets of these requests:" >&2
        sort <<< "$leaks" | uniq -c >&2
        exit 1
    fi
    # The last two are a service that does not accept connections, and one that nginx tried more than once.
    for expected in ' 200 ' ' 400 ' ' 413 ' ' 429 ' \
        ' 502 .* uct=- .* upstream=[0-9.]+:8000 ' ' 502 .* upstream=[0-9.]+:8001[ ,]'; do
        if ! grep -qE "$expected" <<< "$log"; then
            echo "[ERROR] The log of the gateway has no line with '$expected'" >&2
            exit 1
        fi
    done
    echo "The log of the gateway has $(wc -l <<< "$log") lines and no secrets"
}

run() {
    local edition=$1 directory=$2 file status
    local volumes=()
    shift 2
    for file in "$directory"/* "$@"; do
        volumes+=(--volume "$root/$file:/etc/nginx/conf.d/${file##*/}:ro")
    done
    echo "== $directory"
    docker network create "$name" >/dev/null
    # One container is all upstreams and the client, so it sees both ends of every request.
    docker run --detach --name "$name-probe" --network "$name" \
        --network-alias platform-core --network-alias interview-service --network-alias web \
        --env GATEWAY="$name-nginx" --env EDITION="$edition" --env MARKER="$marker" --env PYTHONUNBUFFERED=1 \
        --volume "$root/tests/gateway:/probe:ro" ${snapshots[@]+"${snapshots[@]}"} \
        "$python_image" python /probe/probe.py >/dev/null
    docker run --detach --name "$name-nginx" --network "$name" \
        --volume "$root/gateway/nginx.conf:/etc/nginx/nginx.conf:ro" \
        --volume "$root/gateway/snippets:/etc/nginx/snippets:ro" "${volumes[@]}" \
        "$nginx_image" >/dev/null
    docker exec "$name-nginx" nginx -t
    status=$(docker wait "$name-probe")
    docker logs "$name-probe"
    if [[ $status != 0 ]]; then
        docker logs "$name-nginx" 2>&1 >/dev/null | tail -n 20
        exit 1
    fi
    check_log
    cleanup
}

run development gateway/conf.d tests/gateway/client-address.conf
run self-hosted self-hosted/gateway
echo 'Gateway tests passed'
