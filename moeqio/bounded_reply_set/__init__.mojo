"""Collect bounded binary replies on one owned Core NATS connection."""
from moeqio.messaging.nats_headers import MAX_HEADERS, _decimal, decode_hmsg
from moeqio.messaging.nats_wire import (
    MAX_BODY,
    MAX_LINE,
    decode_msg,
    encode_pub,
)
from moeqio.net.loop_client import (
    close_loopback,
    connect_loopback_until,
    loop_deadline_ms,
)
from moeqio.request_availability import RequestOutcome, _line, _receive, _send


@fieldwise_init
struct ReplySet(Movable):
    """Reply set with kind, replies."""

    comptime NO_RESPONDERS = RequestOutcome.NO_RESPONDERS
    """No responders for ReplySet."""
    comptime DEADLINE = RequestOutcome.UNKNOWN_TIMEOUT
    """Deadline for ReplySet."""
    comptime COUNT_LIMIT = 3
    """Count limit for ReplySet."""
    comptime BYTE_LIMIT = 4
    """Byte limit for ReplySet."""
    var kind: Int
    """Kind for ReplySet."""
    var replies: List[List[UInt8]]
    """Replies for ReplySet."""


def collect_replies(
    port: Int,
    subject: String,
    inbox: String,
    body: Span[UInt8, _],
    server_id: String,
    budget_ms: Int,
    count_cap: Int,
    byte_cap: Int,
) raises -> ReplySet:
    """Run in a task_scope child. Supply a fresh concrete inbox; never replays.

    Args:
        port: Port (Int).
        subject: Subject (String).
        inbox: Inbox (String).
        body: Body (Span[UInt8, _]).
        server_id: Server id (String).
        budget_ms: Budget ms (Int).
        count_cap: Count cap (Int).
        byte_cap: Byte cap (Int).

    Returns:
        The ReplySet result of `collect_replies`.

    Raises:
        Reported failures include: invalid collection limits; expected a distinct nonempty inbox; missing server INFO; unexpected server; expected reply frame.
    """
    if budget_ms < 1 or budget_ms > 60000 or count_cap < 1 or byte_cap < 0:
        raise Error("invalid collection limits")
    var remaining = byte_cap
    var replies = List[List[UInt8]]()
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
        if not info.value().__contains__(
            String('"server_id":"') + server_id + '"'
        ):
            raise Error("unexpected server")
        _send(fd, setup.as_bytes(), deadline)
        _send(fd, Span(pub), deadline)
        while True:
            var control = _line(fd, MAX_LINE, deadline)
            if not control:
                return ReplySet(ReplySet.DEADLINE, replies^)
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
            var payload_size = size
            if headers:
                var header_size = _decimal(
                    String(fields[len(fields) - 2]), MAX_HEADERS
                )
                if header_size > size:
                    raise Error("invalid header length")
                payload_size -= header_size
            if payload_size > remaining:
                return ReplySet(ReplySet.BYTE_LIMIT, replies^)
            var prefix = line + "\r\n"
            var frame = List[UInt8](prefix.as_bytes())
            var start = len(frame)
            frame.resize(start + size + 2, 0)
            if not _receive(fd, Span(frame)[start:], deadline):
                return ReplySet(ReplySet.DEADLINE, replies^)
            if headers:
                var h = decode_hmsg(Span(frame))
                if h.status == 503 and not h.payload:
                    return ReplySet(ReplySet.NO_RESPONDERS, replies^)
                replies.append(h.payload.copy())
            else:
                var msg = decode_msg(Span(frame))
                replies.append(msg.payload.copy())
            remaining -= payload_size
            if len(replies) == count_cap:
                return ReplySet(ReplySet.COUNT_LIMIT, replies^)
    finally:
        close_loopback(fd)
