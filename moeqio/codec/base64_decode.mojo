"""Canonical RFC 4648 Base64 (standard alphabet, no whitespace)."""


def _sextet(byte: UInt8) raises -> Int:
    var c = Int(byte)
    if 65 <= c <= 90:  # A-Z
        return Int(c) - 65
    if 97 <= c <= 122:  # a-z
        return Int(c) - 97 + 26
    if 48 <= c <= 57:  # 0-9
        return Int(c) - 48 + 52
    if c == 43:  # +
        return 62
    if c == 47:  # /
        return 63
    raise Error("invalid Base64 character")


def decode_base64[
    o: Origin[mut=False]
](data: Span[UInt8, o], max_input: Int, max_output: Int) raises -> List[UInt8]:
    """Decode one field into owned bytes. Limits are inclusive byte counts.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).
        max_input: Max input (Int).
        max_output: Max output (Int).

    Returns:
        The List[UInt8] result of `decode_base64`.

    Raises:
        Reported failures include: negative Base64 limit; Base64 input limit exceeded; incomplete Base64 quartet; Base64 output limit exceeded; nonzero Base64 padding bits.
    """
    var n = len(data)
    if max_input < 0 or max_output < 0:
        raise Error("negative Base64 limit")
    if n > max_input:
        raise Error("Base64 input limit exceeded")
    if n % 4 != 0:
        raise Error("incomplete Base64 quartet")
    var padding = 0
    if n and data[n - 1] == 61:  # '='
        padding = 2 if data[n - 2] == 61 else 1
    var size = (n // 4) * 3 - padding
    if size > max_output:
        raise Error("Base64 output limit exceeded")
    var result = List[UInt8](capacity=size)
    for i in range(0, n, 4):
        var a = _sextet(data[i])
        var b = _sextet(data[i + 1])
        result.append(UInt8((a << 2) | (b >> 4)))
        if i == n - 4 and padding == 2:
            if b & 15:
                raise Error("nonzero Base64 padding bits")
            break
        var c = _sextet(data[i + 2])
        result.append(UInt8(((b & 15) << 4) | (c >> 2)))
        if i == n - 4 and padding == 1:
            if c & 3:
                raise Error("nonzero Base64 padding bits")
            break
        result.append(UInt8(((c & 3) << 6) | _sextet(data[i + 3])))
    return result^
