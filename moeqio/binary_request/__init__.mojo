"""One bounded Core NATS RPC on a fresh Linux loopback connection."""
from std.ffi import external_call
from moeqio.messaging.nats_wire import (
    MAX_BODY,
    MAX_LINE,
    _decode_msg,
    _MsgOutcome,
    encode_pub,
)
from moeqio.net.io_read import read_some_until, ReadOutcome
from moeqio.net.io_write import write_some_until, WriteOutcome
from moeqio.net.loop_client import (
    connect_loopback_until,
    close_loopback,
    loop_deadline_ms,
)


@fieldwise_init
struct RequestResult(Movable):
    """Request result with kind, payload."""

    comptime REPLY = 1
    """Reply for RequestResult."""
    comptime UNKNOWN = 2
    """Unknown for RequestResult."""
    var kind: Int
    """Kind for RequestResult."""
    var payload: List[UInt8]  # Owned; meaningful only for REPLY.
    """Owned; meaningful only for REPLY."""

    @staticmethod
    def _unknown() -> Self:
        return Self(Self.UNKNOWN, List[UInt8]())


def _fresh_inbox() raises -> String:
    var nonce = List[UInt8](length=16, fill=0)
    if external_call["getrandom", Int](
        nonce.unsafe_ptr(), len(nonce), UInt32(1)
    ) != len(nonce):
        raise Error("cannot allocate fresh inbox")
    var digits = String("0123456789abcdef")
    var name = List[UInt8](String("_INBOX.").as_bytes())
    for b in nonce:
        name.append(digits.as_bytes()[Int(b) // 16])
        name.append(digits.as_bytes()[Int(b) % 16])
    return String(unsafe_from_utf8=name)


def _write(fd: Int, data: Span[UInt8, _], deadline: Int) -> Bool:
    var pos = 0
    while pos < len(data):
        var wr = write_some_until(fd, data[pos:], deadline)
        if wr.kind != WriteOutcome.PROGRESS:
            return False
        pos += wr.count
    return True


def _hello(fd: Int, deadline: Int) raises:
    var line = List[UInt8]()
    var one = List[UInt8](length=1, fill=0)
    while len(line) < 4096:
        if read_some_until(fd, Span(one), deadline).kind != ReadOutcome.DATA:
            break
        var b = one[0]
        if b == 10 and line and line[len(line) - 1] == 13:
            if String(unsafe_from_utf8=line).startswith("INFO "):
                return
            break
        if (b < 32 and b != 13) or b > 126:
            break
        line.append(b)
    raise Error("missing broker INFO")


def binary_request(
    port: Int, subject: String, body: Span[UInt8, _], budget_ms: Int
) raises -> RequestResult:
    """Call in a task_scope child. Once PUB starts, uncertainty is a result, not a retry.

    Args:
        port: Port (Int).
        subject: Subject (String).
        body: Body (Span[UInt8, _]).
        budget_ms: Budget ms (Int).

    Returns:
        The RequestResult result of `binary_request`.

    Raises:
        Reported failures include: invalid port or budget; subscription write failed.
    """
    if port < 1 or port > 65535 or budget_ms < 1 or budget_ms > 60000:
        raise Error("invalid port or budget")
    var deadline = loop_deadline_ms(budget_ms)
    var inbox = _fresh_inbox()
    var pub = encode_pub(subject, body, inbox)
    var setup = (
        String('CONNECT {"verbose":false,"pedantic":true}\r\nSUB ')
        + inbox
        + " 1\r\n"
    )
    var fd = connect_loopback_until(port, deadline)
    try:
        _hello(fd, deadline)
        if not _write(fd, setup.as_bytes(), deadline):
            raise Error("subscription write failed")
        if not _write(fd, Span(pub), deadline):
            return RequestResult._unknown()
        var frame = List[UInt8]()
        var chunk = List[UInt8](length=1024, fill=0)
        var ping = String("PING\r\n")
        var pong = String("PONG\r\n")
        while True:
            var room = MAX_LINE + MAX_BODY + 4 - len(frame)
            if room == 0:
                return RequestResult._unknown()
            var rd = read_some_until(
                fd, Span(chunk)[: min(room, len(chunk))], deadline
            )
            if rd.kind != ReadOutcome.DATA:
                return RequestResult._unknown()
            frame.extend(Span(chunk)[: rd.count])
            # Only strip complete PINGs at the start of the next frame.
            var pos = 0
            while len(frame) - pos >= ping.byte_length():
                var matches = True
                for i in range(ping.byte_length()):
                    if frame[pos + i] != ping.as_bytes()[i]:
                        matches = False
                        break
                if not matches:
                    break
                if not _write(fd, pong.as_bytes(), deadline):
                    return RequestResult._unknown()
                pos += ping.byte_length()
            if pos:
                var tail_bytes = List[UInt8](Span(frame)[pos:])
                frame = tail_bytes^
            var parsed = _decode_msg(Span(frame))
            if parsed.kind == _MsgOutcome.INCOMPLETE:
                continue
            if parsed.kind != _MsgOutcome.COMPLETE:
                return RequestResult._unknown()
            var msg = parsed.message.take()
            if msg.sid != "1" or msg.subject != inbox:
                return RequestResult._unknown()
            return RequestResult(RequestResult.REPLY, msg.payload.copy())
    finally:
        close_loopback(fd)
