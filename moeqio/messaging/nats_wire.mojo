"""Bounded NATS PUB/MSG framing. No I/O, delivery policy or text payloads."""


comptime MAX_BODY = 16384
"""Max body for nats wire."""
comptime MAX_LINE = 1024
"""Max line for nats wire."""


def _valid_subject(value: String) -> Bool:
    var b = value.as_bytes()
    if len(b) == 0 or len(b) > 255:
        return False
    var dot = True
    for c in b:
        if c < 33 or c > 126 or c == 42 or c == 62 or (dot and c == 46):
            return False
        dot = c == 46
    return not dot


def _subject(value: String) raises:
    if not _valid_subject(value):
        raise Error("invalid subject")


def encode_pub(
    subject: String, data: Span[UInt8, _], reply: String = ""
) raises -> List[UInt8]:
    """Encode pub for nats wire.

    Args:
        subject: Subject (String).
        data: Data (Span[UInt8, _]).
        reply: Reply (String). Defaults to "".

    Returns:
        The List[UInt8] result of `encode_pub`.

    Raises:
        Reported failures include: payload too large.
    """
    _subject(subject)
    if len(data) > MAX_BODY:
        raise Error("payload too large")
    var line = String("PUB ") + subject
    if reply:
        _subject(reply)
        line += " " + reply
    line += " " + String(len(data)) + "\r\n"
    var out_bytes = List[UInt8](line.as_bytes())
    out_bytes.extend(data)
    out_bytes.append(13)
    out_bytes.append(10)
    return out_bytes^


@fieldwise_init
struct Message(Movable):
    """Message with subject, sid, reply, payload, consumed."""

    var subject: String
    """Subject for Message."""
    var sid: String
    """Sid for Message."""
    var reply: String
    """Reply for Message."""
    var payload: List[UInt8]
    """Payload for Message."""
    var consumed: Int
    """Consumed for Message."""


@fieldwise_init
struct _MsgOutcome(Movable):
    comptime INCOMPLETE = 0
    comptime COMPLETE = 1
    comptime MALFORMED = 2

    var kind: Int
    var message: Optional[Message]
    var detail: String

    @staticmethod
    def incomplete(detail: String) -> Self:
        return Self(Self.INCOMPLETE, None, detail)

    @staticmethod
    def malformed(detail: String) -> Self:
        return Self(Self.MALFORMED, None, detail)


def _decode_msg(raw: Span[UInt8, _]) -> _MsgOutcome:
    var end = 0
    while end < len(raw) and raw[end] != 13:
        if end == MAX_LINE:
            return _MsgOutcome.malformed("line too large")
        if raw[end] < 32 or raw[end] > 126:
            return _MsgOutcome.malformed("invalid control line")
        end += 1
    if end + 1 >= len(raw):
        return _MsgOutcome.incomplete("truncated line")
    if raw[end + 1] != 10:
        return _MsgOutcome.malformed("invalid control line")
    var line = String(unsafe_from_utf8=List[UInt8](raw[:end]))
    var fields = line.split(" ")
    if len(fields) not in (4, 5) or String(fields[0]) != "MSG":
        return _MsgOutcome.malformed("expected MSG")
    var subject = String(fields[1])
    if not _valid_subject(subject):
        return _MsgOutcome.malformed("invalid subject")
    var sid = String(fields[2])
    if not sid:
        return _MsgOutcome.malformed("invalid sid")
    for c in sid.as_bytes():
        if c < 48 or c > 57:
            return _MsgOutcome.malformed("invalid sid")
    var reply = String()
    if len(fields) == 5:
        reply = String(fields[3])
        if reply:
            if not _valid_subject(reply):
                return _MsgOutcome.malformed("invalid subject")
    var decimal = String(fields[len(fields) - 1])
    if not decimal:
        return _MsgOutcome.malformed("invalid length")
    var size = 0
    for c in decimal.as_bytes():
        if c < 48 or c > 57:
            return _MsgOutcome.malformed("invalid length")
        size = size * 10 + Int(c) - 48
        if size > MAX_BODY:
            return _MsgOutcome.malformed("payload too large")
    var start = end + 2
    var stop = start + size
    if len(raw) < stop:
        return _MsgOutcome.incomplete("truncated payload")
    if len(raw) == stop or (raw[stop] == 13 and len(raw) == stop + 1):
        return _MsgOutcome.incomplete("truncated terminator")
    if raw[stop] != 13 or raw[stop + 1] != 10:
        return _MsgOutcome.malformed("invalid terminator")
    var msg = Message(
        subject^, sid^, reply^, List[UInt8](raw[start:stop]), stop + 2
    )
    return _MsgOutcome(_MsgOutcome.COMPLETE, msg^, "")


def decode_msg(raw: Span[UInt8, _]) raises -> Message:
    """Decode the first MSG; leave any subsequent bytes to the caller.

    Args:
        raw: Raw (Span[UInt8, _]).

    Returns:
        The Message result of `decode_msg`.

    Raises:
        Propagates errors from the underlying nats wire operations.
    """
    var result = _decode_msg(raw)
    if result.kind != _MsgOutcome.COMPLETE:
        raise Error(result.detail)
    return result.message.take()
