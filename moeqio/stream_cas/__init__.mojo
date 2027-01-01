"""One conditional JetStream append over a fresh, caller-owned Linux socket."""
from std.ffi import c_int, external_call
from moeqio.binary_request import _fresh_inbox
from moeqio.messaging.jetstream_puback import parse_puback, PubAck, _Reader
from moeqio.messaging.nats_headers import Header
from moeqio.messaging.nats_hpub import encode_hpub
from moeqio.messaging.nats_wire import _decode_msg, _MsgOutcome


@fieldwise_init
struct AppendResult(Copyable, Movable):
    """Append result with kind, sequence."""

    comptime UNKNOWN = 0
    """Unknown for AppendResult."""
    comptime CONFIRMED = 1
    """Confirmed for AppendResult."""
    comptime STALE = 2
    """Stale for AppendResult."""
    var kind: Int
    """Kind for AppendResult."""
    var sequence: UInt64  # New stream sequence, only for CONFIRMED.
    """New stream sequence, only for CONFIRMED."""


def _send(fd: Int, data: Span[UInt8, _]) raises:
    var pos = 0
    while pos < len(data):
        # MSG_NOSIGNAL: disconnection is uncertainty, not process termination.
        var n = external_call["send", Int](
            c_int(fd),
            data.unsafe_ptr().unsafe_offset(pos),
            len(data) - pos,
            c_int(0x4000),
        )
        if n <= 0:
            raise Error("socket write failed")
        pos += n


def _hello(fd: Int) raises:
    var line = List[UInt8]()
    while len(line) < 4096:
        var b = UInt8(0)
        if external_call["read", Int](c_int(fd), Pointer(to=b), 1) != 1:
            break
        if b == 10 and line and line[len(line) - 1] == 13:
            if String(unsafe_from_utf8=line).startswith("INFO "):
                return
            break
        if (b < 32 and b != 13) or b > 126:
            break
        line.append(b)
    raise Error("missing broker INFO")


def _stale_error[o: Origin[mut=False]](mut r: _Reader[o]) raises -> Bool:
    r.token(123)
    var code = False
    var err_code = False
    var description = False
    for i in range(3):
        if i:
            r.token(44)
        var key = r.string()
        r.token(58)
        if key == "code" and not code:
            code = r.number() == 400
        elif key == "err_code" and not err_code:
            err_code = r.number() == 10071
        elif key == "description" and not description:
            var text = r.string()
            var prefix = String("wrong last sequence: ")
            if (
                not text.startswith(prefix)
                or text.byte_length() == prefix.byte_length()
            ):
                return False
            for b in text.as_bytes()[prefix.byte_length() :]:
                if b < 48 or b > 57:
                    return False
            description = True
        else:
            return False
    r.token(125)
    return code and err_code and description


def _is_stale(body: String, stream: String) raises -> Bool:
    var r = _Reader(body.as_bytes(), 0)
    r.token(123)
    var named = False
    var zero = False
    var stale = False
    for i in range(3):
        if i:
            r.token(44)
        var key = r.string()
        r.token(58)
        if key == "stream" and not named:
            named = r.string() == stream
        elif key == "seq" and not zero:
            zero = r.number() == 0
        elif key == "error" and not stale:
            stale = _stale_error(r)
        else:
            return False
    r.token(125)
    r.space()
    return named and zero and stale and r.pos == body.byte_length()


def _ack(fd: Int, inbox: String, stream: String) raises -> AppendResult:
    var frame = List[UInt8]()
    var chunk = List[UInt8](length=512, fill=0)
    while len(frame) < 3072:
        var n = external_call["read", Int](
            c_int(fd), chunk.unsafe_ptr(), min(len(chunk), 3072 - len(frame))
        )
        if n <= 0:
            break
        frame.extend(Span(chunk)[:n])
        var parsed = _decode_msg(Span(frame))
        if parsed.kind == _MsgOutcome.INCOMPLETE:
            continue
        if parsed.kind != _MsgOutcome.COMPLETE:
            break
        var msg = parsed.message.take()
        if (
            msg.subject != inbox
            or msg.sid != "1"
            or msg.reply
            or msg.consumed != len(frame)
        ):
            break
        var body = String(from_utf8=Span(msg.payload))
        var ack = parse_puback(body, stream)
        if ack.kind == PubAck.CONFIRMED:
            return AppendResult(AppendResult.CONFIRMED, ack.sequence)
        if _is_stale(body, stream):
            return AppendResult(AppendResult.STALE, 0)
        break
    return AppendResult(AppendResult.UNKNOWN, 0)


def append_if_last(
    fd: Int,
    stream: String,
    subject: String,
    expected: UInt64,
    body: Span[UInt8, _],
) raises -> AppendResult:
    """Compare the last stream sequence on subject (zero for absent); never replay.

    Args:
        fd: Fd (Int).
        stream: Stream (String).
        subject: Subject (String).
        expected: Expected (UInt64).
        body: Body (Span[UInt8, _]).

    Returns:
        The AppendResult result of `append_if_last`.

    Raises:
        Reported failures include: stream required; expected a simple stream name.
    """
    if not stream:
        raise Error("stream required")
    for byte in stream.as_bytes():
        var b = Int(byte)
        if not (
            48 <= b <= 57 or 65 <= b <= 90 or 97 <= b <= 122 or b in (45, 95)
        ):
            raise Error("expected a simple stream name")
    var inbox = _fresh_inbox()
    var headers = List[Header]()
    headers.append(Header("Nats-Expected-Stream", stream.copy()))
    headers.append(
        Header("Nats-Expected-Last-Subject-Sequence", String(expected))
    )
    var encoded = encode_hpub(subject, headers, body)
    # The shared encoder has no reply argument. Insert the reply token
    # immediately after its validated subject; leave both byte counts intact.
    var split = 5 + subject.byte_length()
    var frame = List[UInt8](Span(encoded)[:split])
    frame.extend((" " + inbox).as_bytes())
    frame.extend(Span(encoded)[split:])
    _hello(fd)
    var setup = (
        String(
            'CONNECT {"verbose":false,"pedantic":true,"headers":true}\r\nSUB '
        )
        + inbox
        + " 1\r\n"
    )
    _send(fd, setup.as_bytes())
    try:
        _send(fd, Span(frame))
        return _ack(fd, inbox, stream)
    except:
        return AppendResult(AppendResult.UNKNOWN, 0)
