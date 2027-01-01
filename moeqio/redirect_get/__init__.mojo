"""Bounded GET-only redirects for a fixed loopback HTTP origin."""
from moeqio.http_request_writer import _check_target, encode_request
from moeqio.http_response_reader import WireResponse
from moeqio.net.loop_client import (
    close_loopback,
    connect_loopback_until,
    loop_deadline_ms,
)
from moeqio.net.loop_response import read_response_until
from moeqio.net.loop_serving import write_all_until


def _resolve(
    base: String, var location: String, strip_fragment: Bool
) raises -> String:
    if strip_fragment:
        var fragment = location.find("#").or_else(-1)
        if fragment == 0:
            return base.copy()
        if fragment > 0:
            var prefix = String(location[byte=:fragment])
            location = prefix^
    if not location or location.startswith("//"):
        raise Error("expected same-origin origin-form redirect")
    # Validate the reference before dot removal can hide malformed segments.
    if location.startswith("/"):
        _check_target(location)
    else:
        _check_target(String("/", location))

    var q = base.find("?").or_else(-1)
    var base_path = base[byte=:q] if q >= 0 else base[byte=:]
    if location.startswith("?"):
        return String(base_path, location)
    q = location.find("?").or_else(-1)
    if q < 0:
        q = len(location.as_bytes())
    var path = String(location[byte=:q])
    if not path.startswith("/"):
        # RFC 3986 path-noscheme forbids ':' in the first segment.
        if ":" in path.split("/")[0]:
            raise Error("expected same-origin origin-form redirect")
        path = String(base_path[byte = : base_path.rfind("/").or_else(-1) + 1], path)

    var segments = List[String]()
    var parts = path.split("/")
    for i in range(1, len(parts)):
        if parts[i] == ".." and segments:
            _ = segments.pop()
        if parts[i] == "." or parts[i] == "..":
            if i == len(parts) - 1:
                segments.append("")
        else:
            segments.append(String(parts[i]))
    return String("/", "/".join(segments), location[byte=q:])


def redirect_get(
    port: Int,
    var target: String,
    max_hops: Int,
    budget_ms: Int,
    strip_fragment: Bool = False,
) raises -> List[UInt8]:
    """From a task_scope child, fetch a complete 200 body or raise.

    Args:
        port: Port (Int).
        target: Target (String) transferred to the callee.
        max_hops: Max hops (Int).
        budget_ms: Budget ms (Int).
        strip_fragment: Strip fragment (Bool). Defaults to False.

    Returns:
        The List[UInt8] result of `redirect_get`.

    Raises:
        Reported failures include: expected nonnegative hop cap and positive budget; write timed out; redirect hop limit reached; redirect missing Location.
    """
    if max_hops < 0 or budget_ms <= 0:
        raise Error("expected nonnegative hop cap and positive budget")
    var deadline = loop_deadline_ms(budget_ms)
    var followed = 0
    while True:
        # Validate origin form before opening a socket, even for the first GET.
        var request = encode_request("GET", target, "127.0.0.1", port, [])
        var fd = connect_loopback_until(port, deadline)
        var response: WireResponse
        try:
            if not write_all_until(fd, request, deadline):
                raise Error("write timed out")
            response = read_response_until(fd, deadline, False, True, True)
        finally:
            close_loopback(fd)
        var status = response.status
        if status == 200:
            return response.body.copy()
        if (
            status != 301
            and status != 302
            and status != 303
            and status != 307
            and status != 308
        ):
            raise Error(String("unexpected HTTP status ", status))
        if followed >= max_hops:
            raise Error("redirect hop limit reached")
        if "location" not in response.headers:
            raise Error("redirect missing Location")
        target = _resolve(target, response.headers["location"], strip_fragment)
        followed += 1