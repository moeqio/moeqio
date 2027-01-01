"""Gzip fetch: fetch_report."""

from std.ffi import external_call, c_int
from moeqio.http_response_reader import WireResponse
from moeqio.io.atomic_output import replace_bytes
from moeqio.net.loop_client import (
    close_loopback,
    connect_loopback_until,
    loop_deadline_ms,
)
from moeqio.net.loop_response import read_response_until
from moeqio.net.loop_serving import write_all_until


def fetch_report(
    port: Int,
    budget_ms: Int,
    path: String,
    expanded_cap: Int,
    *,
    concatenated: Bool = False,
) raises:
    """Fetch GET /report inside a task and publish after validating every allowed member.

    Args:
        port: Port (Int).
        budget_ms: Budget ms (Int).
        path: Path to use.
        expanded_cap: Expanded cap (Int).
        concatenated: Concatenated (Bool). Defaults to False.

    Raises:
        Reported failures include: invalid port or network budget; expanded cap must be 0..16777216 bytes; request write failed; expected HTTP 200; expected Content-Encoding: gzip.
    """
    if port < 1 or port > 65535 or budget_ms < 1 or budget_ms > 60000:
        raise Error("invalid port or network budget")
    if expanded_cap < 0 or expanded_cap > 16 * 1024 * 1024:
        raise Error("expanded cap must be 0..16777216 bytes")
    var request = String(
        "GET /report HTTP/1.1\r\nHost: 127.0.0.1:",
        port,
        "\r\nAccept-Encoding: gzip\r\nConnection: close\r\n\r\n",
    )
    var data = List[UInt8]()
    data.extend(request.as_bytes())
    var deadline = loop_deadline_ms(budget_ms)
    var fd = connect_loopback_until(port, deadline)
    var response: WireResponse
    try:
        if not write_all_until(fd, data, deadline):
            raise Error("request write failed")
        response = read_response_until(
            fd, deadline, False, allow_chunked=True, allow_close=True
        )
    finally:
        close_loopback(fd)
    if response.status != 200:
        raise Error("expected HTTP 200")
    if (
        "content-encoding" not in response.headers
        or response.headers["content-encoding"].lower() != "gzip"
    ):
        raise Error("expected Content-Encoding: gzip")
    var plain = List[UInt8](length=expanded_cap + 1, fill=0)
    var n = external_call["moeqio_gzip_decode", c_int](
        response.body.unsafe_ptr(),
        UInt32(len(response.body)),
        plain.unsafe_ptr(),
        UInt32(len(plain)),
        c_int(concatenated),
    )
    if n == -2:
        raise Error("expanded body exceeds cap")
    if n < 0:
        raise Error("invalid or incomplete gzip body")
    plain.resize(Int(n), 0)
    replace_bytes(path, plain)
