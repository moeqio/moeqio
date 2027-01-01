"""Verified content fetch: fetch_verified."""

from std.ffi import external_call, c_int
from moeqio.http_response_reader import WireResponse
from moeqio.interim_response import read_get_response_until
from moeqio.io.atomic_output import replace_bytes
from moeqio.net.loop_client import (
    close_loopback,
    connect_loopback_until,
    loop_deadline_ms,
)
from moeqio.net.loop_serving import write_all_until


def fetch_verified(port: Int, budget_ms: Int, path: String) raises:
    """Publish a complete identity response only after verifying its Content-Digest.

    Args:
        port: Port (Int).
        budget_ms: Budget ms (Int).
        path: Path to use.

    Raises:
        Reported failures include: invalid port or network budget; request write failed; expected HTTP 200; expected a full response; expected identity coding.
    """
    if port < 1 or port > 65535 or budget_ms < 1 or budget_ms > 60000:
        raise Error("invalid port or network budget")
    var request = String(
        "GET /sample HTTP/1.1\r\nHost: 127.0.0.1:",
        port,
        "\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n",
    )
    var data = List[UInt8]()
    data.extend(request.as_bytes())
    var deadline = loop_deadline_ms(budget_ms)
    var fd = connect_loopback_until(port, deadline)
    var response: WireResponse
    try:
        if not write_all_until(fd, data, deadline):
            raise Error("request write failed")
        response = read_get_response_until(fd, deadline)
    finally:
        close_loopback(fd)
    if response.status != 200:
        raise Error("expected HTTP 200")
    if "content-range" in response.headers:
        raise Error("expected a full response")
    if (
        "content-encoding" in response.headers
        and response.headers["content-encoding"].lower() != "identity"
    ):
        raise Error("expected identity coding")
    if "content-digest" not in response.headers:
        raise Error("missing Content-Digest")
    # Compare against canonical serialization rather than accepting arbitrary
    # Structured Fields dictionaries or lenient base64 decoding.
    var field = response.headers["content-digest"].as_bytes()
    if not external_call["moeqio_matches_sha256_field", c_int](
        response.body.unsafe_ptr(),
        UInt(len(response.body)),
        field.unsafe_ptr(),
        UInt(len(field)),
    ):
        raise Error("invalid or mismatched Content-Digest")
    replace_bytes(path, response.body)
