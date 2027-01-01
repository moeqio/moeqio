"""Whole-response dispatch for handlers with known representation lengths."""
from moeqio.http_wire import WireRequest, encode_response
from moeqio.router import Router, RouteResult, RouteStatus


def _header_bytes(header: String) -> List[UInt8]:
    var response = List[UInt8]()
    for byte in header.as_bytes():
        response.append(byte)
    return response^


def dispatch_representation(
    router: Router,
    request: WireRequest,
    describe: def(RouteResult, WireRequest) raises thin -> Int,
    produce: def(RouteResult, WireRequest) raises thin -> List[UInt8],
    max_response_body_bytes: Int,
) raises -> List[UInt8]:
    """Describe matched requests first. HEAD never calls produce. A non-HEAD
    body must match the advertised byte length before framing succeeds.

    Args:
        router: Router (Router).
        request: Request (WireRequest).
        describe: Describe (def(RouteResult, WireRequest) raises thin -> Int).
        produce: Produce (def(RouteResult, WireRequest) raises thin -> List[UInt8]).
        max_response_body_bytes: Max response body bytes (Int).

    Returns:
        The List[UInt8] result of `dispatch_representation`.

    Raises:
        Reported failures include: unsupported route outcome; negative representation length; response body limit exceeded; representation length mismatch.
    """
    var query = request.target.find("?").or_else(-1)
    var route = router.route(
        request.method, request.target
    ) if query < 0 else router.route(
        request.method, String(request.target[byte=:query])
    )
    if route.status == RouteStatus.not_found:
        return encode_response(404, List[UInt8](), 0)
    if route.status == RouteStatus.method_not_allowed:
        return _header_bytes(
            String(
                "HTTP/1.1 405 \r\nAllow: ",
                String(", ").join(route.allow),
                "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
            )
        )
    if route.status != RouteStatus.matched:
        raise Error("unsupported route outcome")
    var size = describe(route, request)
    if size < 0:
        raise Error("negative representation length")
    if size > max_response_body_bytes:
        raise Error("response body limit exceeded")
    if request.method == "HEAD":
        return _header_bytes(
            String(
                "HTTP/1.1 200 \r\nContent-Length: ",
                size,
                "\r\nConnection: close\r\n\r\n",
            )
        )
    var body = produce(route, request)
    if len(body) != size:
        raise Error("representation length mismatch")
    return encode_response(200, body, max_response_body_bytes)