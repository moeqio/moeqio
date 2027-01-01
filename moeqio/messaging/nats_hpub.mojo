"""Offline, bounded NATS header publish encoding."""
from moeqio.messaging.nats_headers import Header, MAX_HEADERS
from moeqio.messaging.nats_wire import MAX_BODY, _subject


def encode_hpub(
    subject: String, headers: List[Header], data: Span[UInt8, _]
) raises -> List[UInt8]:
    """Return one owned HPUB frame, preserving field order and binary payload.

    Args:
        subject: Subject (String).
        headers: Headers (List[Header]).
        data: Data (Span[UInt8, _]).

    Returns:
        The List[UInt8] result of `encode_hpub`.

    Raises:
        Reported failures include: headers too large; invalid header name; invalid header value; total too large.
    """
    _subject(subject)
    var block = String("NATS/1.0\r\n")
    for i in range(len(headers)):
        ref field = headers[i]
        var name = field.name.as_bytes()
        var value = field.value.as_bytes()
        # Reserve ': ', the field CRLF and the final empty line.
        var remaining = MAX_HEADERS - len(block.as_bytes()) - 6
        if len(name) > remaining or len(value) > remaining - len(name):
            raise Error("headers too large")
        if not len(name):
            raise Error("invalid header name")
        for c in name:
            if c < 33 or c > 126 or c == 58:
                raise Error("invalid header name")
        for c in value:
            if c < 32 or c > 126:
                raise Error("invalid header value")
        block += field.name + ": " + field.value + "\r\n"
    block += "\r\n"
    var h = len(block.as_bytes())
    if len(data) > MAX_BODY - h:
        raise Error("total too large")
    var line = (
        "HPUB "
        + subject
        + " "
        + String(h)
        + " "
        + String(h + len(data))
        + "\r\n"
    )
    var frame = List[UInt8](line.as_bytes())
    frame.extend(block.as_bytes())
    frame.extend(data)
    frame.append(13)
    frame.append(10)
    return frame^
