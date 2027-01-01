"""Dispatch a JSON health check in memory; no socket is opened."""
from std.testing import assert_equal
from moeqio.http_wire import WireRequest
from moeqio.router import Router, RouteResult
from moeqio.web_dispatch import WebResponse
from moeqio.web_service import dispatch_wire


def health(route: RouteResult, request: WireRequest) raises -> WebResponse:
    var response = WebResponse(200, '{"ok":true}')
    response.add_header("Content-Type", "application/json")
    return response^


def call_api(
    router: Router, var method: String, var path: String
) raises -> String:
    var request = WireRequest(method^, path^, Dict[String, String](), 0, [])
    var wire = dispatch_wire(router, request, health, 64)
    return String(from_utf8=wire)


def main() raises:
    var router = Router()
    router.register("GET", "/health", 1)

    var ok = call_api(router, "GET", "/health")
    assert_equal(ok.startswith("HTTP/1.1 200 "), True)
    assert_equal("\r\nContent-Type: application/json\r\n" in ok, True)
    assert_equal(ok.endswith('\r\n\r\n{"ok":true}'), True)
    var denied = call_api(router, "POST", "/health")
    assert_equal(denied.startswith("HTTP/1.1 405 "), True)
    assert_equal("\r\nAllow: GET, HEAD\r\n" in denied, True)
    assert_equal(
        call_api(router, "GET", "/missing").startswith("HTTP/1.1 404 "), True
    )
    print("PASS: 200 JSON, 405 Allow, 404")
