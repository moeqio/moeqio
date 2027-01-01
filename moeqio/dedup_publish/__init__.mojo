"""One JetStream publish on a borrowed, fresh connected Linux socket."""
from std.ffi import c_int, external_call
from moeqio.binary_request import _fresh_inbox
from moeqio.messaging.jetstream_puback import parse_puback, PubAck
from moeqio.messaging.nats_headers import Header
from moeqio.messaging.nats_hpub import encode_hpub
from moeqio.messaging.nats_wire import _decode_msg, _MsgOutcome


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


def _ack(fd: Int, inbox: String, stream: String) raises -> PubAck:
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
        if msg.subject != inbox or msg.sid != "1" or msg.reply:
            break
        var body = String(from_utf8=Span(msg.payload))
        # The pinned server appends this field to a duplicate success. Only
        # project that exact suffix, then require a normal confirmed PubAck.
        comptime SUFFIX = ',"duplicate": true}'
        if body.endswith(SUFFIX):
            var ordinary = (
                String(
                    from_utf8=body.as_bytes()[
                        : body.byte_length() - String(SUFFIX).byte_length()
                    ]
                )
                + "}"
            )
            var ack = parse_puback(ordinary, stream)
            if ack.kind == PubAck.CONFIRMED:
                return ack^
            break
        return parse_puback(body, stream)
    return PubAck(PubAck.UNKNOWN, 0)


def publish_once(
    fd: Int,
    stream: String,
    subject: String,
    message_id: String,
    body: Span[UInt8, _],
) raises -> PubAck:
    """No reconnect or replay. Validation/setup errors precede the HPUB.

    Args:
        fd: Fd (Int).
        stream: Stream (String).
        subject: Subject (String).
        message_id: Message id (String).
        body: Body (Span[UInt8, _]).

    Returns:
        The PubAck result of `publish_once`.

    Raises:
        Reported failures include: stream and message ID required; message ID must be visible ASCII without spaces.
    """
    if not stream or not message_id:
        raise Error("stream and message ID required")
    for b in message_id.as_bytes():
        if b < 33 or b > 126:
            raise Error("message ID must be visible ASCII without spaces")
    var inbox = _fresh_inbox()
    var headers = List[Header]()
    headers.append(Header("Nats-Msg-Id", message_id.copy()))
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
        return PubAck(PubAck.UNKNOWN, 0)
