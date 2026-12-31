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
from typing import Any, NamedTuple
from urllib.parse import unquote

GATEWAY = os.environ["GATEWAY"]
OWN_HEALTH = b"nginx-gateway"
SELF_HOSTED = os.environ["EDITION"] == "self-hosted"
# Stands for a secret. tests/gateway.sh searches the log of the gateway for it.
MARKER = os.environ["MARKER"]
SNAPSHOTS = Path("/snapshots")
SERVICES = {"platform-core": 8000, "interview-service": 8001, "web": 3000}
ID = "3f2b8c1e-5d4a-4f6b-9a7c-0e1d2c3b4a59"
FRONTEND = "http://localhost:3000"
LARGE = 16 * 1024 * 1024
# The example handshake from RFC 6455, section 1.3.
WEBSOCKET_HEADERS = {
    "Connection": "Upgrade",
    "Upgrade": "websocket",
    "Sec_WebSocket_Version": "13",
    "Sec_WebSocket_Key": "dGhlIHNhbXBsZSBub25jZQ==",
}
WEBSOCKET_ACCEPT = "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="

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


def build_route_pattern(routes: set[str]) -> re.Pattern[str]:
    return re.compile("|".join(re.sub(r"\\\{\w+\\\}", "[^/]+", re.escape(route)) + "/?" for route in routes))


PRIVATE = build_route_pattern(INTERNAL_ROUTES | SERVICE_ROUTES)


def get_application_path(target: str) -> str:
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


def create_client_address() -> str:
    number = next(numbers)
    return f"198.18.{number // 256}.{number % 256}"


def check(condition: bool, message: str) -> None:
    global checks
    checks += 1
    if not condition:
        failures.append(message)


class Upstream(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    is_broken = False
    answer_size = 0

    def answer(self) -> None:
        service = self.server.service  # type: ignore[attr-defined]
        client = self.headers["X-Forwarded-For"].split(",")[0]
        received[client].append((service, self.requestline.split(" ")[1]))
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if self.is_broken:
            self.close_connection = True
            return
        if service == "interview-service" and self.headers.get("Upgrade") == "websocket":
            self.accept_websocket()
            return
        path = get_application_path(self.path)
        # The web application has no other pages. The services answer everything that they could have a route for.
        if service == "web":
            found = path.startswith(("/login", "/workspace-invitation", "/api/auth/"))
        else:
            found = not re.search(r"//|/\.{1,2}(/|$)", path)
        self.send_response(200 if found else 404)
        if self.headers.get("Authorization") == f"Bearer {MARKER}-admin":
            self.send_header("X-Probe-Authenticated", "yes")
        if origin := self.headers.get("Origin"):
            self.send_header("Access-Control-Allow-Origin", origin)
        self.send_header("Content-Length", str(self.answer_size))
        self.end_headers()
        self.wfile.write(bytes(self.answer_size))

    def accept_websocket(self) -> None:
        if (
            self.request_version != "HTTP/1.1"
            or self.headers.get("Connection", "").lower() != "upgrade"
            or self.headers.get("Sec-WebSocket-Version") != WEBSOCKET_HEADERS["Sec_WebSocket_Version"]
            or self.headers.get("Sec-WebSocket-Key") != WEBSOCKET_HEADERS["Sec_WebSocket_Key"]
        ):
            self.send_error(400)
            return
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", WEBSOCKET_ACCEPT)
        self.end_headers()
        self.close_connection = True

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_OPTIONS = answer

    def log_message(self, format: str, *args: object) -> None:
        pass


def send_request(
    target: str, method: str = "GET", client: str | None = None, body: bytes = b"", **headers: str
) -> Reply:
    client = client or create_client_address()
    connection = http.client.HTTPConnection(GATEWAY, 80, timeout=10)
    connection.putrequest(method, target, skip_accept_encoding=True)
    connection.putheader("X-Forwarded-For", client)
    for name, value in headers.items():
        connection.putheader(name.replace("_", "-"), value)
    if body:
        connection.putheader("Content-Length", str(len(body)))
    connection.endheaders(body or None)
    response = connection.getresponse()
    answer = b"" if response.status == 101 else response.read()
    connection.close()
    return Reply(response.status, response.headers, answer, received.pop(client, []))


def wait_for_gateway() -> None:
    global GATEWAY
    for _ in range(240):
        try:
            # One lookup instead of one for every request.
            GATEWAY = socket.gethostbyname(GATEWAY)
            if send_request("/health").status == 200:
                return
        except OSError:
            pass
        time.sleep(0.5)
    sys.exit("The gateway did not start")


def fill_route(route: str) -> str:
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


def generate_disguises(path: str) -> Iterator[str]:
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
        for parent_segment in ("../", "..%2f", "%2E%2e%2F", ".%2e/", "..;/", "..%5c", "%252e%252e%252f"):
            yield f"{prefix}/{parent_segment * depth}{path[1:]}"
        yield f"{prefix}{path}"
        yield f"{prefix}?{path}"
        yield f"{prefix}#{path}"
        yield f"{prefix}%23/{'../' * (depth + 1)}{path[1:]}"
        yield f"{prefix}%3f/{'../' * (depth + 1)}{path[1:]}"
        # The other way round: the gateway sees a public path, and the application could stop at the private one.
        depth = path.count("/")
        for parent_segment in ("/..", "%2f..", "/%2e%2e"):
            yield f"{path}{parent_segment * depth}{prefix}"
            yield f"{path}{parent_segment * (depth - 1)}{prefix.removeprefix('/api')}"
        for separator in ("#", "%23", "%3f", ";", "%00"):
            yield f"{path}{separator}{'/..' * (depth + 1)}{prefix}"
            yield f"{path}{separator}/{'../' * (depth + 1)}{prefix[1:]}"


def check_private_routes() -> None:
    others = {"/api/internal", "/api/internal/x", "/internal", "/internal/x", "/api/v1/internal/x"}
    pool = ThreadPoolExecutor(16)
    for route in sorted(INTERNAL_ROUTES | SERVICE_ROUTES | others):
        targets = list(dict.fromkeys(generate_disguises(fill_route(route))))
        for target, reply in zip(targets, pool.map(send_request, targets), strict=True):
            leaks = [
                f"{service} {raw}"
                for service, raw in reply.received
                if service != "web" and PRIVATE.fullmatch(get_application_path(raw))
            ]
            check(not leaks, f"{target} reached a private route: {leaks}")
            public = [raw for _, raw in reply.received if get_application_path(raw).startswith(PUBLIC_PREFIXES)]
            answered = 200 <= reply.status < 300 and OWN_HEALTH not in reply.body
            check(not answered or bool(public), f"{target} was answered with {reply.status}")

    reply = send_request("/health")
    check(OWN_HEALTH in reply.body and not reply.received, "/health is not the one of the gateway")
    check(send_request("/nginx_status", client="203.0.113.7").status == 403, "/nginx_status is public")


def check_public_routes() -> None:
    profile_path = "/api/v1/user/me/?a=%2F&b=1"
    reply = send_request(profile_path)
    check(reply.status == 200 and reply.received == [("platform-core", profile_path)], f"{profile_path}: {reply}")

    websocket = "/api/v1/interview/ws"
    reply = send_request(websocket, **WEBSOCKET_HEADERS)
    check(reply.status == 101 and reply.received == [("interview-service", websocket)], f"{websocket}: {reply}")
    check(reply.headers.get("Sec-WebSocket-Accept") == WEBSOCKET_ACCEPT, "Missing handshake response")
    for path in (f"{websocket}/", f"{websocket}/x", "/api/v1/interview/", "/api/v1/interview"):
        check(send_request(path).status == 404, f"{path} is public")

    for page in ("/login", "/api/auth/login"):
        expected = (200, [("web", page)]) if SELF_HOSTED else (404, [])
        reply = send_request(page)
        check((reply.status, reply.received) == expected, f"{page}: {reply}")

    for path in ("/api/v1/users-extra", "/api/v1/workspaces_old/1", "/api/v1/admin/ops/feature-flags"):
        reply = send_request(path)
        check(reply.status == 404 and not reply.received, f"Unexpected upstream for {path}")

    for path in ("/api/v1/assessments/admin/feedback", "/api/v1/billing/admin/plan-requests"):
        target = f"{path}?page=1&filter=a%2Fb&filter=&filter=a+b&page=2"
        reply = send_request(target, Authorization=f"Bearer {MARKER}-admin")
        check(reply.status == 200 and reply.received == [("platform-core", target)], f"Changed target for {path}")
        check(reply.headers.get("X-Probe-Authenticated") == "yes", f"Missing authorization for {path}")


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
                reply = send_request(fill_route(path), method.upper())
                check(
                    reply.status == 200 and reply.received == [(service, fill_route(path))],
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
    client = create_client_address()
    for _ in range(20):
        preflight = send_request(signup, "OPTIONS", client, Origin=FRONTEND, Access_Control_Request_Method="POST")
        check(preflight.status == 200, f"A preflight request was limited: {preflight.status}")
    statuses = [send_request(signup, "POST", client, Origin=FRONTEND).status for _ in range(6)]
    check(statuses == [200] * 6, f"The preflight requests used up the limit: {statuses}")
    refused = send_request(signup, "POST", client, Origin=FRONTEND)
    check_refusal("The rate limit", refused, 429, "TOO_MANY_REQUESTS", visible)
    foreign = send_request(signup, "POST", client, Origin="http://localhost.example.com")
    check_refusal("The rate limit for a foreign origin", foreign, 429, "TOO_MANY_REQUESTS", None)

    upload = f"/api/v1/workspaces/{ID}/cvs"
    refused = send_request(upload, "POST", Origin=FRONTEND, Content_Length=str(12 * 1024 * 1024))
    check_refusal("The size limit", refused, 413, "FILE_TOO_LARGE", visible)

    answered = send_request("/api/v1/user/me/", Origin=FRONTEND)
    allowed = answered.headers.get_all("Access-Control-Allow-Origin")
    check(allowed == [FRONTEND], f"The gateway changed the CORS headers of the service: {allowed}")


def send_tokens(case: str, method: str = "GET", client: str | None = None, **options: Any) -> list[int]:
    """Sends a secret in every place where one can be. The name of the case is part of the secret."""
    token = f"{MARKER}-{case}"
    headers = {
        "Authorization": f"Bearer {token}-authorization",
        "Cookie": f"refresh_token={token}-cookie",
        "Referer": f"{FRONTEND}/workspace-invitation?token={token}-referer",
    }
    targets = [
        f"/api/v1/workspace-invitations/{token}-path/accept",
        f"/api/v1/auth/reset-password/{token}-path",
        f"/api/v1/auth/verify-email/{token}-path",
        f"/api/v1/user/data-export/{token}-path",
        f"/api/v1/user/me/?token={token}-query",
        f"/workspace-invitation?token={token}-query",
        f"/api/auth/login?token={token}-query",
    ]
    statuses = [send_request(target, method, client, **options, **headers).status for target in targets]
    websocket = {**WEBSOCKET_HEADERS, "Sec_WebSocket_Protocol": f"{token}-protocol"}
    target = f"/api/v1/interview/ws?token={token}-query"
    return [*statuses, send_request(target, "GET", client, **options, **headers, **websocket).status]


def send_malformed(case: str, start: str, headers: str = "") -> None:
    token = f"{MARKER}-malformed-{case}"
    with socket.create_connection((GATEWAY, 80), timeout=10) as connection:
        message = f"{start}\r\nHost: gateway\r\n{headers}Referer: /?token={{token}}\r\nConnection: close\r\n\r\n"
        connection.sendall(message.format(token=token).encode())
        status = connection.makefile("rb").readline()
    check(status.split()[1:2] == [b"400"], f"The malformed request {case}: {status!r}")


def check_token_requests(servers: list[ThreadingHTTPServer]) -> None:
    """Requests that nginx answers, refuses or cannot pass on. The dead upstreams come last."""
    # The development gateway has no pages of the web application.
    page = 200 if SELF_HOSTED else 404
    statuses = send_tokens("normal")
    check(statuses == [200] * 5 + [page, page, 101], f"Requests with tokens: {statuses}")

    client = create_client_address()
    for target in ("/api/v1/auth/signup", "/api/auth/login"):
        for _ in range(30):
            send_request(target, "POST", client)
    statuses = send_tokens("limited", client=client)
    login = 429 if SELF_HOSTED else 404
    check(statuses == [200, 429, 429, 200, 200, page, login, 101], f"Requests over the rate limit: {statuses}")

    statuses = send_tokens("large", "POST", Content_Length=str(12 * 1024 * 1024))
    check(statuses == [413] * 8, f"Requests with a large body: {statuses}")

    # nginx warns about every body that it keeps in a file.
    Upstream.answer_size = LARGE
    statuses = send_tokens("buffered", "POST", body=bytes(1024 * 1024))
    Upstream.answer_size = 0
    check(statuses == [200] * 5 + [page, page, 101], f"Requests with buffered bodies: {statuses}")

    send_malformed("space", "GET /api/v1/auth/reset-password/{token} x HTTP/1.1")
    send_malformed("escape", "GET /api/v1/auth/reset-password/{token}%zz HTTP/1.1")
    send_malformed("root", "GET /../../{token} HTTP/1.1")
    send_malformed("line", "{token}")
    send_malformed("host", "GET /api/v1/auth/reset-password/{token} HTTP/1.1", "Host: {token}\r\n")
    send_malformed("length", "POST /api/v1/auth/reset-password/{token} HTTP/1.1", "Content-Length: {token}\r\n")
    send_malformed("header", "GET /api/v1/auth/reset-password/{token} HTTP/1.1", f"X-Long: {'x' * 40_000}\r\n")

    page = 502 if SELF_HOSTED else 404
    # It stays true for the dead upstreams: nginx could have a connection that is still open.
    Upstream.is_broken = True
    statuses = send_tokens("broken")
    check(statuses == [502] * 5 + [page, page, 502], f"Requests to broken upstreams: {statuses}")
    for server in servers:
        server.shutdown()
        server.server_close()
    statuses = send_tokens("dead")
    check(statuses == [502] * 5 + [page, page, 502], f"Requests to dead upstreams: {statuses}")


def main() -> None:
    servers = []
    for service, port in SERVICES.items():
        server = ThreadingHTTPServer(("", port), Upstream)
        server.service = service  # type: ignore[attr-defined]
        threading.Thread(target=server.serve_forever, daemon=True).start()
        servers.append(server)
    wait_for_gateway()
    check_public_routes()
    check_private_routes()
    check_refusals()
    if SNAPSHOTS.is_dir():
        check_snapshots()
    check_token_requests(servers)
    for failure in failures[:40]:
        print(f"FAILED {failure}")
    print(f"{checks} checks, {len(failures)} failures")
    sys.exit(bool(failures))


if __name__ == "__main__":
    main()
