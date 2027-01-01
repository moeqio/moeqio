"""Ordered UTF-8 form bodies, not URLs. Malformed percent escapes are literal;
invalid decoded UTF-8 is an error. Limits are inclusive and byte-based.
"""

comptime MAX_WIRE = 65536
"""Max wire for form urlencoded."""
comptime MAX_PAIRS = 256
"""Max pairs for form urlencoded."""
comptime MAX_COMPONENT = 4096
"""Max component for form urlencoded."""


@fieldwise_init
struct FormPair(Copyable, Movable):
    """Form pair with key, value."""

    var key: String
    """Key for FormPair."""
    var value: String
    """Value for FormPair."""


def _digit(b: UInt8) -> Int:
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 65 and b <= 70:
        return Int(b) - 55
    if b >= 97 and b <= 102:
        return Int(b) - 87
    return -1


def _decode(data: Span[UInt8, _]) raises -> String:
    var buf = List[UInt8]()
    var pos = 0
    while pos < len(data):
        if len(buf) == MAX_COMPONENT:
            raise Error("form component limit")
        var b = data[pos]
        pos += 1
        if b == 43:
            b = 32
        elif b == 37 and len(data) - pos >= 2:
            var hi = _digit(data[pos])
            var lo = _digit(data[pos + 1])
            if hi >= 0 and lo >= 0:
                b = UInt8(16 * hi + lo)
                pos += 2
        buf.append(b)
    return String(from_utf8=buf)


def decode_form(data: Span[UInt8, _]) raises -> List[FormPair]:
    """Return owned pairs; ignore empty segments, split on the first '='.

    Args:
        data: Data (Span[UInt8, _]).

    Returns:
        The List[FormPair] result of `decode_form`.

    Raises:
        Reported failures include: form wire limit; form pair limit.
    """
    if len(data) > MAX_WIRE:
        raise Error("form wire limit")
    var result = List[FormPair]()
    var start = 0
    while start < len(data):
        var end = start
        while end < len(data) and data[end] != 38:
            end += 1
        if start < end:
            if len(result) == MAX_PAIRS:
                raise Error("form pair limit")
            var sep = start
            while sep < end and data[sep] != 61:
                sep += 1
            result.append(
                FormPair(
                    _decode(data[start:sep]),
                    _decode(data[min(sep + 1, end) : end]),
                )
            )
        start = end + 1
    return result^


def _put(mut buf: List[UInt8], b: UInt8) raises:
    if len(buf) == MAX_WIRE:
        raise Error("form wire limit")
    buf.append(b)


def _encode(mut buf: List[UInt8], text: String) raises:
    var data = text.as_bytes()
    if len(data) > MAX_COMPONENT:
        raise Error("form component limit")
    var digits = "0123456789ABCDEF".as_bytes()
    for b in data:
        if b == 32:
            _put(buf, 43)
        elif (
            (b >= 48 and b <= 57)
            or (b >= 65 and b <= 90)
            or (b >= 97 and b <= 122)
            or b == 42
            or b == 45
            or b == 46
            or b == 95
        ):
            _put(buf, b)
        else:
            _put(buf, 37)
            _put(buf, digits[Int(b >> 4)])
            _put(buf, digits[Int(b & 15)])


def encode_form(pairs: List[FormPair]) raises -> String:
    """Serialize without sorting, always emitting '=' even for empty values.

    Args:
        pairs: Pairs (List[FormPair]).

    Returns:
        The String result of `encode_form`.

    Raises:
        Reported failures include: form pair limit.
    """
    if len(pairs) > MAX_PAIRS:
        raise Error("form pair limit")
    var buf = List[UInt8]()
    for i in range(len(pairs)):
        if i:
            _put(buf, 38)
        _encode(buf, pairs[i].key)
        _put(buf, 61)
        _encode(buf, pairs[i].value)
    return String(unsafe_from_utf8=buf)  # ASCII only.
