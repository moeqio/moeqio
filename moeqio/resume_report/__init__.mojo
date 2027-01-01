"""Resume a bounded identity-coded report under exclusive file ownership."""
from moeqio.http_response_reader import WireResponse
from moeqio.io.atomic_output import replace_bytes
from moeqio.net.loop_client import (
    close_loopback,
    connect_loopback_until,
    loop_deadline_ms,
)
from moeqio.net.loop_response import read_response_until
from moeqio.net.loop_serving import write_all_until
from moeqio.range_validator import matches_if_range

comptime MAX_REPORT = 65536
"""Max report for resume report."""


def resume_report(port: Int, path: String, tag: String) raises -> Int:
    """Publish once; tag must be the caller's trusted validator for path's bytes.

    Args:
        port: Port (Int).
        path: Path to use.
        tag: Tag (String).

    Returns:
        The Int result of `resume_report`.

    Raises:
        Reported failures include: expected loopback port and strong ETag; expected a nonempty prefix of at most 64 KiB; request write failed; expected identity coding; partial response validator mismatch.
    """
    if not (1 <= port <= 65535) or not matches_if_range(tag, tag):
        raise Error("expected loopback port and strong ETag")
    var prefix: List[UInt8]
    with open(path, "r") as src:
        prefix = src.read_bytes(MAX_REPORT + 1)
    var start = len(prefix)
    if not (0 < start <= MAX_REPORT):
        raise Error("expected a nonempty prefix of at most 64 KiB")
    var request = String(
        "GET /report HTTP/1.1\r\nHost: 127.0.0.1:",
        port,
        "\r\nRange: bytes=",
        start,
        "-\r\nIf-Range: ",
        tag,
        "\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n",
    )
    var wire = List[UInt8]()
    wire.extend(request.as_bytes())
    var deadline = loop_deadline_ms(5000)
    var fd = connect_loopback_until(port, deadline)
    var response: WireResponse
    try:
        if not write_all_until(fd, wire, deadline):
            raise Error("request write failed")
        response = read_response_until(fd, deadline, False)
    finally:
        close_loopback(fd)
    if (
        response.headers.get("content-encoding", "identity").lower()
        != "identity"
    ):
        raise Error("expected identity coding")
    if response.status == 200 and "content-range" not in response.headers:
        replace_bytes(path, response.body)
    elif response.status == 206:
        if response.headers.get("etag", "") != tag:
            raise Error("partial response validator mismatch")
        var total = start + len(response.body)
        var expected = String("bytes ", start, "-", total - 1, "/", total)
        if (
            not response.body
            or total > MAX_REPORT
            or response.headers.get("content-range", "") != expected
        ):
            raise Error("expected a complete suffix with known total")
        prefix.extend(Span(response.body))
        replace_bytes(path, prefix)
    else:
        raise Error("expected a full 200 or a validated 206")
    return response.status
