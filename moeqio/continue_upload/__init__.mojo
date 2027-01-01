"""Single-attempt, known-length HTTP/1.1 upload from a sole-reader pipe."""
from std.ffi import c_int, external_call
from moeqio.http_response_reader import ResponseReader, WireResponse
from moeqio.interim_response import (
    MAX_INTERIM_BYTES,
    MAX_INTERIM_HEADS,
    _check_interim,
)
from moeqio.net.io_read import ReadOutcome, read_some_until
from moeqio.net.io_write import WriteOutcome, write_some_until
from moeqio.net.loop_client import (
    close_loopback,
    connect_loopback_until,
    loop_deadline_ms,
)


def _send(fd: Int, data: Span[UInt8, _], end: Int) raises:
    var sent = 0
    while sent < len(data):
        var w = write_some_until(fd, data[sent:], end)
        if w.kind != WriteOutcome.PROGRESS:
            raise Error("upload write failed or expired")
        sent += w.count


def _send_body(src: c_int, fd: Int, length: Int, end: Int) raises:
    var buf = List[UInt8](length=4096, fill=0)
    var remaining = length
    while remaining:
        # Sole reader: after readiness, read cannot block waiting for more bytes.
        if (
            external_call["ms_wait_fd_until", Int](Int(src), 0, end) != 1
            or loop_deadline_ms(0) >= end
        ):
            raise Error("input wait failed or expired")
        var n = external_call["read", Int](
            src, buf.unsafe_ptr(), min(remaining, len(buf))
        )
        if n <= 0:
            raise Error("short upload input or read failure")
        _send(fd, Span(buf)[:n], end)
        remaining -= n


def upload_until(
    port: Int, src: c_int, length: Int, end: Int
) raises -> WireResponse:
    """Borrow src in a task child. Connect once; never retry a partial transfer.

    Args:
        port: Port (Int).
        src: Src (c_int).
        length: Length (Int).
        end: End (Int).

    Returns:
        The WireResponse result of `upload_until`.

    Raises:
        Reported failures include: invalid upload arguments; response read failed, truncated or expired; invalid response head byte; informational response limit exceeded.
    """
    if port < 1 or port > 65535 or length <= 0 or src < 0:
        raise Error("invalid upload arguments")
    var fd = connect_loopback_until(port, end)
    try:
        var request = String(
            "POST /upload HTTP/1.1\r\nHost: 127.0.0.1:",
            port,
            "\r\nExpect: 100-continue\r\nContent-Length: ",
            length,
            "\r\nConnection: close\r\n\r\n",
        )
        _send(fd, request.as_bytes(), end)
        var final = ResponseReader(8192, 65536)
        var head = List[UInt8]()
        var buf = List[UInt8](length=4096, fill=0)
        var sent = False
        var in_final = False
        var count = 0
        var used = 0
        while True:
            var read = read_some_until(fd, Span(buf), end)
            if read.kind != ReadOutcome.DATA:
                raise Error("response read failed, truncated or expired")
            var data = Span(buf)[: read.count]
            var i = 0
            while i < len(data):
                if in_final:
                    if final.feed(data[i:]):
                        return final^.finish()
                    break
                var b = data[i]
                var n = len(head)
                head.append(b)
                i += 1
                # Once classified, delegate the entire final message to the reader.
                if n == 9 and b != 49:
                    in_final = True
                    _ = final.feed(Span(head))
                    continue
                if (
                    (n > 0 and head[n - 1] == 13) != (b == 10)
                    or (b < 32 and b != 9 and b != 10 and b != 13)
                    or b > 126
                ):
                    raise Error("invalid response head byte")
                if n >= 9 and (
                    count == MAX_INTERIM_HEADS
                    or used + len(head) > MAX_INTERIM_BYTES
                ):
                    raise Error("informational response limit exceeded")
                if n >= 3 and b == 10 and head[n - 2] == 10:
                    _check_interim(head)
                    if head[10] == 48 and head[11] == 48 and not sent:
                        _send_body(src, fd, length, end)
                        sent = True
                    count += 1
                    used += len(head)
                    head.clear()
    finally:
        close_loopback(fd)
