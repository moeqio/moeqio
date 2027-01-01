"""One bounded Core NATS request on an owned Linux loopback connection."""
from moeqio.messaging.nats_headers import _decimal, decode_hmsg
from moeqio.messaging.nats_wire import (
    MAX_BODY,
    MAX_LINE,
    decode_msg,
    encode_pub,
)
from moeqio.net.io_read import ReadOutcome, read_some_until
from moeqio.net.io_write import WriteOutcome, write_some_until
from moeqio.net.loop_client import (
    close_loopback,
    connect_loopback_until,
    loop_deadline_ms,
)


@fieldwise_init
struct RequestOutcome(Movable):
    """Request outcome with kind, payload."""

    comptime REPLY = 0
    """Reply for RequestOutcome."""
    comptime NO_RESPONDERS = 1
    """No responders for RequestOutcome."""
    comptime UNKNOWN_TIMEOUT = 2
    """Unknown timeout for RequestOutcome."""
    var kind: Int
    """Kind for RequestOutcome."""
    var payload: List[UInt8]  # Owned binary bytes for REPLY, otherwise empty.
    """Owned binary bytes for REPLY, otherwise empty."""


def _send(fd: Int, data: Span[UInt8, _], deadline: Int) raises:
    var pos = 0
    while pos < len(data):
        var w = write_some_until(fd, data[pos:], deadline)
        if w.kind != WriteOutcome.PROGRESS:
            raise Error("could not finish writing NATS command")
        pos += w.count


def _receive[
    o: MutOrigin
](fd: Int, dst: Span[UInt8, o], deadline: Int) raises -> Bool:
    var pos = 0
    while pos < len(dst):
        var r = read_some_until(fd, dst[pos:], deadline)
        if r.kind == ReadOutcome.DEADLINE:
            return False
        if r.kind != ReadOutcome.DATA:
            raise Error("NATS connection closed, cancelled or failed")
        pos += r.count
    return True


def _line(fd: Int, cap: Int, deadline: Int) raises -> Optional[String]:
    var data = List[UInt8]()
    var one = List[UInt8](length=1, fill=0)
    while len(data) <= cap:
        if not _receive(fd, Span(one), deadline):
            return None
        if one[0] == 13:
            if not _receive(fd, Span(one), deadline):
                return None
            if one[0] != 10:
                raise Error("invalid NATS line ending")
            return String(unsafe_from_utf8=data)
        if one[0] < 32 or one[0] > 126:
            raise Error("invalid NATS control byte")
        data.append(one[0])
    raise Error("NATS control line too long")


def request_once(
    port: Int,
    subject: String,
    inbox: String,
    body: Span[UInt8, _],
    budget_ms: Int,
) raises -> RequestOutcome:
    """Call from a task_scope child with a fresh, caller-owned inbox name.

    A reply deadline after sending is inconclusive, not permission to replay.
    Setup, I/O and protocol errors raise. Never reconnects or republishes.

    Args:
        port: Port (Int).
        subject: Subject (String).
        inbox: Inbox (String).
        body: Body (Span[UInt8, _]).
        budget_ms: Budget ms (Int).

    Returns:
        The RequestOutcome result of `request_once`.

    Raises:
        Reported failures include: expected a distinct nonempty inbox; missing server INFO; expected reply frame; uncorrelated reply.
    """
    if not inbox or inbox == subject:
        raise Error("expected a distinct nonempty inbox")
    var pub = encode_pub(subject, body, inbox)
    var setup = (
        String(
            "CONNECT"
            ' {"verbose":false,"headers":true,"no_responders":true}\r\nSUB '
        )
        + inbox
        + " 1\r\n"
    )
    var deadline = loop_deadline_ms(budget_ms)
    var fd = connect_loopback_until(port, deadline)
    try:
        var info = _line(fd, 4096, deadline)
        if not info or not info.value().startswith("INFO "):
            raise Error("missing server INFO")
        _send(fd, setup.as_bytes(), deadline)
        _send(fd, Span(pub), deadline)
        while True:
            var control = _line(fd, MAX_LINE, deadline)
            if not control:
                return RequestOutcome(RequestOutcome.UNKNOWN_TIMEOUT, [])
            var line = control.take()
            if line == "PING":
                _send(fd, String("PONG\r\n").as_bytes(), deadline)
                continue
            var fields = line.split(" ")
            var headers = line.startswith("HMSG ")
            var count = 5 if headers else 4
            if (not headers and not line.startswith("MSG ")) or len(
                fields
            ) not in (count, count + 1):
                raise Error("expected reply frame")
            if String(fields[1]) != inbox or String(fields[2]) != "1":
                raise Error("uncorrelated reply")
            var size = _decimal(String(fields[len(fields) - 1]), MAX_BODY)
            var prefix = line + "\r\n"
            var frame = List[UInt8](prefix.as_bytes())
            var start = len(frame)
            frame.resize(start + size + 2, 0)
            if not _receive(fd, Span(frame)[start:], deadline):
                return RequestOutcome(RequestOutcome.UNKNOWN_TIMEOUT, [])
            if headers:
                var h = decode_hmsg(Span(frame))
                if h.status == 503 and not h.payload:
                    return RequestOutcome(RequestOutcome.NO_RESPONDERS, [])
                return RequestOutcome(RequestOutcome.REPLY, h.payload.copy())
            var msg = decode_msg(Span(frame))
            return RequestOutcome(RequestOutcome.REPLY, msg.payload.copy())
    finally:
        close_loopback(fd)
