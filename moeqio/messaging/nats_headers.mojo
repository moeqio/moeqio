"""Decode one bounded server-generated HMSG. No I/O or delivery policy."""
from moeqio.messaging.nats_wire import MAX_LINE, MAX_BODY, _subject

comptime MAX_HEADERS = 4096
"""Max headers for nats headers."""


@fieldwise_init
struct Header(Movable):
    """Header with name, value."""

    var name: String
    """Name for Header."""
    var value: String
    """Value for Header."""


@fieldwise_init
struct HeaderMessage(Movable):
    """Header message with subject, sid, reply, status, description, headers."""

    var subject: String
    """Subject for HeaderMessage."""
    var sid: String
    """Sid for HeaderMessage."""
    var reply: String
    """Reply for HeaderMessage."""
    var status: Int  # zero for ordinary data, independent of payload length
    """Zero for ordinary data, independent of payload length."""
    var description: String
    """Description for HeaderMessage."""
    var headers: List[Header]
    """Headers for HeaderMessage."""
    var payload: List[UInt8]
    """Payload for HeaderMessage."""
    var consumed: Int
    """Consumed for HeaderMessage."""


def _line(raw: Span[UInt8, _], start: Int, limit: Int) raises -> Int:
    var i = start
    while i < len(raw) and raw[i] != 13:
        if i - start >= limit:
            raise Error("line too large")
        if raw[i] < 32 or raw[i] > 126:
            raise Error("expected printable ASCII")
        i += 1
    if i + 1 >= len(raw) or raw[i + 1] != 10:
        raise Error("expected CRLF")
    return i


def _decimal(text: String, cap: Int) raises -> Int:
    if not text:
        raise Error("missing decimal")
    var n = 0
    for c in text.as_bytes():
        if c < 48 or c > 57:
            raise Error("invalid decimal")
        n = n * 10 + Int(c) - 48
        if n > cap:
            raise Error("length exceeds limit")
    return n


def _text(b: Span[UInt8, _]) -> String:
    # Only called on slices validated by _line.
    return String(unsafe_from_utf8=List[UInt8](b))


def decode_hmsg(raw: Span[UInt8, _]) raises -> HeaderMessage:
    """Decode hmsg for nats headers.

    Args:
        raw: Raw (Span[UInt8, _]).

    Returns:
        The HeaderMessage result of `decode_hmsg`.

    Raises:
        Reported failures include: expected HMSG; missing sid; invalid sid; invalid frame lengths; invalid frame terminator.
    """
    var end = _line(raw, 0, MAX_LINE)
    var control = _text(raw[:end])
    var fields = control.split(" ")
    if len(fields) not in (5, 6) or String(fields[0]) != "HMSG":
        raise Error("expected HMSG")
    var subject = String(fields[1])
    _subject(subject)
    var sid = String(fields[2])
    if not sid:
        raise Error("missing sid")
    for c in sid.as_bytes():
        if c < 48 or c > 57:
            raise Error("invalid sid")
    var reply = String()
    if len(fields) == 6:
        reply = String(fields[3])
        # The pinned server leaves the reply slot empty on pull status.
        if reply:
            _subject(reply)
    var h = _decimal(String(fields[len(fields) - 2]), MAX_HEADERS)
    var n = _decimal(String(fields[len(fields) - 1]), MAX_BODY)
    var start = end + 2
    var stop = start + n
    if h > n or stop + 2 > len(raw):
        raise Error("invalid frame lengths")
    if raw[stop] != 13 or raw[stop + 1] != 10:
        raise Error("invalid frame terminator")
    var block = raw[start : start + h]
    var e = _line(block, 0, MAX_HEADERS)
    var first = _text(block[:e])
    var status = 0
    var description = String()
    if first != "NATS/1.0":
        if not first.startswith("NATS/1.0 ") or e < 12:
            raise Error("invalid header preamble")
        status = _decimal(_text(block[9:12]), 999)
        if status < 100 or (e > 12 and block[12] != 32):
            raise Error("invalid status")
        if e > 12:
            description = _text(block[13:e])
    var headers = List[Header]()
    var pos = e + 2
    while True:
        e = _line(block, pos, MAX_HEADERS)
        if e == pos:
            if e + 2 != h:
                raise Error("unexpected bytes after header terminator")
            break
        var sep = pos
        while sep < e and block[sep] != 58:
            if block[sep] == 32:
                raise Error("invalid header name")
            sep += 1
        if sep == pos or sep == e:
            raise Error("invalid header field")
        var value = sep + 1
        while value < e and block[value] == 32:
            value += 1
        headers.append(Header(_text(block[pos:sep]), _text(block[value:e])))
        pos = e + 2
    return HeaderMessage(
        subject^,
        sid^,
        reply^,
        status,
        description^,
        headers^,
        List[UInt8](raw[start + h : stop]),
        stop + 2,
    )
