"""Conditional retrieval of a bounded binary report."""
from moeqio.codec.hex_bytes import encode_hex

comptime MAX_REPORT_BYTES = 512
"""Max report bytes for conditional report."""


def _weak_match(
    value: String, current: String, allow_list: Bool = False
) raises -> Bool:
    var data = value.as_bytes()
    var i = 0
    var matched = False
    while True:
        if i + 1 < len(data) and data[i] == 87 and data[i + 1] == 47:  # W/
            i += 2
        var start = i
        if i == len(data) or data[i] != 34:
            raise Error("expected quoted entity tag")
        i += 1
        while i < len(data) and data[i] != 34:
            if data[i] < 33 or data[i] > 126:
                raise Error("invalid ASCII entity tag")
            i += 1
        if i == len(data):
            raise Error("unterminated entity tag")
        i += 1
        if value[byte=start:i] == current:
            matched = True  # Validate remaining members even after a match.
        if i == len(data):
            return matched
        while i < len(data) and (data[i] == 32 or data[i] == 9):
            i += 1
        if not allow_list or i == len(data) or data[i] != 44:
            raise Error("unexpected data after entity tag")
        i += 1
        while i < len(data) and (data[i] == 32 or data[i] == 9):
            i += 1


def conditional_get(
    body: List[UInt8], condition: Optional[String], allow_list: Bool = False
) raises -> List[UInt8]:
    """Encode 200 or bodyless 304; invalid normalized field values raise.

    Args:
        body: Body (List[UInt8]).
        condition: Condition (Optional[String]).
        allow_list: Allow list (Bool). Defaults to False.

    Returns:
        The List[UInt8] result of `conditional_get`.

    Raises:
        Propagates errors from the underlying conditional report operations.
    """
    var hex = encode_hex(Span(body), MAX_REPORT_BYTES, 2 * MAX_REPORT_BYTES)
    var tag = String('"', String(from_utf8=hex), '"')
    var matched = False
    if condition:
        matched = _weak_match(condition.value(), tag, allow_list)
    var head = String("HTTP/1.1 304 Not Modified\r\n") if matched else String(
        "HTTP/1.1 200 OK\r\nContent-Length: ", len(body), "\r\n"
    )
    head += String("ETag: ", tag, "\r\nConnection: close\r\n\r\n")
    var wire = List[UInt8]()
    for b in head.as_bytes():
        wire.append(b)
    if not matched:
        for b in body:
            wire.append(b)
    return wire^
