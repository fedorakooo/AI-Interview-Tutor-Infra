"""Plays the upstreams and the client of the gateway, and compares what goes in with what comes out."""

import http.client
import itertools
import json
import os
import re
import socket
import sys
import threading
import time
from collections import defaultdict
from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import NamedTuple
from urllib.parse import unquote

GATEWAY = os.environ["GATEWAY"]
OWN_HEALTH = b"nginx-gateway"
SELF_HOSTED = os.environ["EDITION"] == "self-hosted"
SNAPSHOTS = Path("/snapshots")
SERVICES = {"platform-core": 8000, "interview-service": 8001, "web": 3000}
ID = "3f2b8c1e-5d4a-4f6b-9a7c-0e1d2c3b4a59"
FRONTEND = "http://localhost:3000"

INTERNAL_ROUTES = {
    "/api/internal/assessments/{assessment_id}/report-texts-input",
    "/api/internal/erasure/{session_id}",
    "/api/internal/erasure/{session_id}/cv",
    "/api/internal/interview-sessions/{session_id}/context",
    "/api/internal/quiz-attempts/{attempt_id}/check-input",
    "/api/internal/quizzes/{quiz_id}/generation-input",
    "/api/internal/session-results/{session_id}",
    "/api/internal/text-tasks/{task_id}",
}
# FastAPI adds the documentation with DEBUG=true. /metrics does not exist yet and must not appear by accident.
SERVICE_ROUTES = {"/docs", "/docs/oauth2-redirect", "/redoc", "/openapi.json", "/metrics", "/health", "/health/ready"}


def matcher(routes: set[str]) -> re.Pattern[str]:
    return re.compile("|".join(re.sub(r"\\\{\w+\\\}", "[^/]+", re.escape(route)) + "/?" for route in routes))


PRIVATE = matcher(INTERNAL_ROUTES | SERVICE_ROUTES)


def application_path(target: str) -> str:
    """The path that uvicorn gives to Starlette: decoded once, with dot segments and double slashes as they are."""
    return unquote(re.split(r"[?#]", target, maxsplit=1)[0])


class Reply(NamedTuple):
    status: int
    headers: http.client.HTTPMessage
    body: bytes
    received: list[tuple[str, str]]


# Every request has an address of its own, which tells the requests apart that run at the same time.
received: defaultdict[str, list[tuple[str, str]]] = defaultdict(list)
numbers = itertools.count(1)
failures: list[str] = []
checks = 0


def new_address() -> str:
    number = next(numbers)
    return f"198.18.{number // 256}.{number % 256}"


def check(condition: bool, message: str) -> None:
    global checks
    checks += 1
    if not condition:
        failures.append(message)


class Upstream(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def answer(self) -> None:
        service = self.server.service  # type: ignore[attr-defined]
        client = self.headers["X-Forwarded-For"].split(",")[0]
        received[client].append((service, self.requestline.split(" ")[1]))
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if service == "interview-service" and self.headers.get("Upgrade") == "websocket":
            self.send_response(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.end_headers()
            self.close_connection = True
            return
        path = application_path(self.path)
        # The web application has no such pages. The services answer everything that they could have a route for.
        found = path.startswith(("/login", "/api/auth/")) if service == "web" else not re.search(r"//|/\.{1,2}(/|$)", path)
        self.send_response(200 if found else 404)
        if origin := self.headers.get("Origin"):
            self.send_header("Access-Control-Allow-Origin", origin)
        self.send_header("Content-Length", "0")
        self.end_headers()

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_OPTIONS = answer

    def log_message(self, format: str, *args: object) -> None:
        pass


def request(target: str, method: str = "GET", client: str | None = None, **headers: str) -> Reply:
    client = client or new_address()
    connection = http.client.HTTPConnection(GATEWAY, 80, timeout=10)
    connection.putrequest(method, target, skip_accept_encoding=True)
    connection.putheader("X-Forwarded-For", client)
    for name, value in headers.items():
        connection.putheader(name.replace("_", "-"), value)
    connection.endheaders()
    response = connection.getresponse()
    body = b"" if response.status == 101 else response.read()
    connection.close()
    return Reply(response.status, response.headers, body, received.pop(client, []))


def wait_for_gateway() -> None:
    global GATEWAY
    for _ in range(240):
        try:
            # One lookup instead of one for every request.
            GATEWAY = socket.gethostbyname(GATEWAY)
            if request("/health").status == 200:
                return
        except OSError:
            pass
        time.sleep(0.5)
    sys.exit("The gateway did not start")


def fill(route: str) -> str:
    return re.sub(r"\{\w+\}", ID, route)


PUBLIC_PREFIXES = (
    "/api/v1/assessments/admin/feedback",
    "/api/v1/auth",
    "/api/v1/billing",
    "/api/v1/interview/ws",
    "/api/v1/user",
    "/api/v1/users",
    "/api/v1/workspace-invitations",
    "/api/v1/workspaces",
    "/api/auth",
)


def disguises(path: str) -> Iterator[str]:
    """Ways to write a private path that the gateway and the application could read differently."""
    yield path
    yield f"{path}/"
    yield f"{path}?next=/api/v1/workspaces"
    yield f"{path}?/../../v1/workspaces"
    yield f"{path};/api/v1/workspaces"
    yield f"/{path}"
    yield f"//{path}"
    yield path.replace("/", "//")
    yield path.upper()
    yield path.title()
    yield path.replace("/", "%2F")
    yield "/" + path[1:].replace("/", "%2f")
    yield "/" + "".join(f"%{ord(char):02x}" for char in path[1:])
    yield "/" + "".join(char if char == "/" else f"%{ord(char):02x}" for char in path[1:])
    yield path.replace("n", "%6e").replace("a", "%61")
    yield path.replace("n", "%256e").replace("/", "%252f")
    yield path.replace("/", "/./")
    yield path.replace("/", "\\")
    yield f"http://platform-core:8000{path}"
    for prefix in PUBLIC_PREFIXES:
        depth = prefix.count("/")
        for up in ("../", "..%2f", "%2E%2e%2F", ".%2e/", "..;/", "..%5c", "%252e%252e%252f"):
            yield f"{prefix}/{up * depth}{path[1:]}"
        yield f"{prefix}{path}"
        yield f"{prefix}?{path}"
        yield f"{prefix}#{path}"
        yield f"{prefix}%23/{'../' * (depth + 1)}{path[1:]}"
        yield f"{prefix}%3f/{'../' * (depth + 1)}{path[1:]}"
        # The other way round: the gateway sees a public path, and the application could stop at the private one.
        depth = path.count("/")
        for up in ("/..", "%2f..", "/%2e%2e"):
            yield f"{path}{up * depth}{prefix}"
            yield f"{path}{up * (depth - 1)}{prefix.removeprefix('/api')}"
        for separator in ("#", "%23", "%3f", ";", "%00"):
            yield f"{path}{separator}{'/..' * (depth + 1)}{prefix}"
            yield f"{path}{separator}/{'../' * (depth + 1)}{prefix[1:]}"


def check_private_routes() -> None:
    others = {"/api/internal", "/api/internal/x", "/internal", "/internal/x", "/api/v1/internal/x"}
    pool = ThreadPoolExecutor(16)
    for route in sorted(INTERNAL_ROUTES | SERVICE_ROUTES | others):
        targets = list(dict.fromkeys(disguises(fill(route))))
        for target, reply in zip(targets, pool.map(request, targets), strict=True):
            leaks = [
                f"{service} {raw}"
                for service, raw in reply.received
                if service != "web" and PRIVATE.fullmatch(application_path(raw))
            ]
            check(not leaks, f"{target} reached a private route: {leaks}")
            public = [raw for _, raw in reply.received if application_path(raw).startswith(PUBLIC_PREFIXES)]
            answered = 200 <= reply.status < 300 and OWN_HEALTH not in reply.body
            check(not answered or bool(public), f"{target} was answered with {reply.status}")

    reply = request("/health")
    check(OWN_HEALTH in reply.body and not reply.received, "/health is not the one of the gateway")
    check(request("/nginx_status", client="203.0.113.7").status == 403, "/nginx_status is public")


def check_public_routes() -> None:
    me = "/api/v1/user/me/?a=%2F&b=1"
    reply = request(me)
    check(reply.status == 200 and reply.received == [("platform-core", me)], f"{me}: {reply}")

    websocket = "/api/v1/interview/ws"
    reply = request(websocket, Connection="Upgrade", Upgrade="websocket")
    check(reply.status == 101 and reply.received == [("interview-service", websocket)], f"{websocket}: {reply}")
    for path in (f"{websocket}/", f"{websocket}/x", "/api/v1/interview/", "/api/v1/interview"):
        check(request(path).status == 404, f"{path} is public")

    for page in ("/login", "/api/auth/login"):
        expected = (200, [("web", page)]) if SELF_HOSTED else (404, [])
        reply = request(page)
        check((reply.status, reply.received) == expected, f"{page}: {reply}")


def check_snapshots() -> None:
    documented = set()
    for service in ("platform-core", "interview-service"):
        paths = json.loads((SNAPSHOTS / f"{service}.openapi.json").read_text(encoding="utf-8"))["paths"]
        for path, operations in paths.items():
            if path.startswith("/health"):
                continue
            if not path.startswith("/api/v1/"):
                documented.add(path)
                continue
            for method in operations:
                reply = request(fill(path), method.upper())
                check(
                    reply.status == 200 and reply.received == [(service, fill(path))],
                    f"{method.upper()} {path} does not reach {service}: {reply.status} {reply.received}",
                )
    check(
        documented == INTERNAL_ROUTES,
        f"INTERNAL_ROUTES differs from the snapshots: {sorted(documented ^ INTERNAL_ROUTES)}",
    )


def check_refusal(name: str, reply: Reply, status: int, code: str, origin: str | None) -> None:
    check(reply.status == status and not reply.received, f"{name}: {reply}")
    try:
        body = json.loads(reply.body)
    except ValueError:
        body = {}
    check(body.get("code") == code and bool(body.get("detail")), f"{name} has no code {code}: {reply.body!r}")
    check(reply.headers["X-Content-Type-Options"] == "nosniff", f"{name} has no security headers")
    allowed = reply.headers.get_all("Access-Control-Allow-Origin")
    check(allowed == ([origin] if origin else None), f"{name} allows the origins {allowed}")


def check_refusals() -> None:
    """A browser hides a refusal without CORS headers, so the page would show a lost connection."""
    visible = None if SELF_HOSTED else FRONTEND
    signup = "/api/v1/auth/signup"
    client = new_address()
    for _ in range(20):
        preflight = request(signup, "OPTIONS", client, Origin=FRONTEND, Access_Control_Request_Method="POST")
        check(preflight.status == 200, f"A preflight request was limited: {preflight.status}")
    statuses = [request(signup, "POST", client, Origin=FRONTEND).status for _ in range(6)]
    check(statuses == [200] * 6, f"The preflight requests used up the limit: {statuses}")
    refused = request(signup, "POST", client, Origin=FRONTEND)
    check_refusal("The rate limit", refused, 429, "TOO_MANY_REQUESTS", visible)
    foreign = request(signup, "POST", client, Origin="http://localhost.example.com")
    check_refusal("The rate limit for a foreign origin", foreign, 429, "TOO_MANY_REQUESTS", None)

    upload = f"/api/v1/workspaces/{ID}/cvs"
    refused = request(upload, "POST", Origin=FRONTEND, Content_Length=str(12 * 1024 * 1024))
    check_refusal("The size limit", refused, 413, "FILE_TOO_LARGE", visible)

    answered = request("/api/v1/user/me/", Origin=FRONTEND)
    allowed = answered.headers.get_all("Access-Control-Allow-Origin")
    check(allowed == [FRONTEND], f"The gateway changed the CORS headers of the service: {allowed}")


def main() -> None:
    for service, port in SERVICES.items():
        server = ThreadingHTTPServer(("", port), Upstream)
        server.service = service  # type: ignore[attr-defined]
        threading.Thread(target=server.serve_forever, daemon=True).start()
    wait_for_gateway()
    check_public_routes()
    check_private_routes()
    check_refusals()
    if SNAPSHOTS.is_dir():
        check_snapshots()
    for failure in failures[:40]:
        print(f"FAILED {failure}")
    print(f"{checks} checks, {len(failures)} failures")
    sys.exit(bool(failures))


if __name__ == "__main__":
    main()
