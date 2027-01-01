"""W3C Trace Context Level 1 next-hop traceparent (version 00 only)."""


def _nibble(b: UInt8) -> Int:
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 97 and b <= 102:
        return Int(b) - 97 + 10
    return -1


def _valid_id(data: Span[UInt8, _]) -> Bool:
    var nonzero = False
    for b in data:
        var n = _nibble(b)
        if n < 0:
            return False
        nonzero |= n != 0
    return nonzero


def propagate(inbound: StringSpan, child: StringSpan) -> Optional[String]:
    """Return no header on invalid input. The caller owns child ID generation.

    Args:
        inbound: Inbound (StringSpan).
        child: Child (StringSpan).

    Returns:
        The Optional[String] result of `propagate`.
    """
    var b = inbound.as_bytes()
    if (
        len(b) != 55
        or not inbound.startswith("00-")
        or b[35] != 45
        or b[52] != 45
    ):
        return None
    if not _valid_id(b[3:35]) or not _valid_id(b[36:52]):
        return None
    if len(child.as_bytes()) != 16 or not _valid_id(child.as_bytes()):
        return None
    if child == StringSpan(unsafe_from_utf8=b[36:52]):
        return None
    var low = _nibble(b[54])
    if _nibble(b[53]) < 0 or low < 0:
        return None
    # Only the sampled bit is defined by Level 1; clear reserved bits.
    var flags = "01" if low & 1 else "00"
    return String(StringSpan(unsafe_from_utf8=b[:36]), child, "-", flags)