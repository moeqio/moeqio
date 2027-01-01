"""Canonical padded RFC 4648 Base32. Errors never return a partial field."""


def _check(size: Int, max_input: Int, max_output: Int) raises:
    if max_input < 0 or max_output < 0:
        raise Error("negative Base32 limit")
    if size > max_input:
        raise Error("Base32 input limit exceeded")


def encode_base32[
    o: Origin[mut=False]
](data: Span[UInt8, o], max_input: Int, max_output: Int) raises -> List[UInt8]:
    """Encode borrowed bytes to owned ASCII. Both byte limits are inclusive.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).
        max_input: Max input (Int).
        max_output: Max output (Int).

    Returns:
        The List[UInt8] result of `encode_base32`.

    Raises:
        Reported failures include: Base32 output limit exceeded.
    """
    var n = len(data)
    _check(n, max_input, max_output)
    var groups = n // 5 + Int(n % 5 != 0)
    if groups > max_output // 8:
        raise Error("Base32 output limit exceeded")
    var result = List[UInt8](capacity=groups * 8)
    var digits = String("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    var alphabet = digits.as_bytes()
    var acc = 0
    var bits = 0
    for byte in data:
        acc = (acc << 8) | Int(byte)
        bits += 8
        while bits >= 5:
            bits -= 5
            result.append(alphabet[(acc >> bits) & 31])
        acc &= (1 << bits) - 1
    if bits:
        result.append(alphabet[acc << (5 - bits)])
    while len(result) % 8:
        result.append(61)
    return result^


def _digit(c: Int) raises -> Int:
    if 65 <= c <= 90:
        return c - 65
    if 50 <= c <= 55:
        return c - 50 + 26
    raise Error("invalid Base32 character")


def decode_base32[
    o: Origin[mut=False]
](data: Span[UInt8, o], max_input: Int, max_output: Int) raises -> List[UInt8]:
    """Decode a whole uppercase field; reject whitespace and nonzero pad bits.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).
        max_input: Max input (Int).
        max_output: Max output (Int).

    Returns:
        The List[UInt8] result of `decode_base32`.

    Raises:
        Reported failures include: incomplete Base32 quantum; invalid Base32 padding; Base32 output limit exceeded; nonzero Base32 padding bits.
    """
    var n = len(data)
    _check(n, max_input, max_output)
    if n % 8:
        raise Error("incomplete Base32 quantum")
    var end = n
    while end and data[end - 1] == 61:
        end -= 1
    var pad = n - end
    if pad != 0 and pad != 1 and pad != 3 and pad != 4 and pad != 6:
        raise Error("invalid Base32 padding")
    var size = end // 8 * 5 + (end % 8) * 5 // 8
    if size > max_output:
        raise Error("Base32 output limit exceeded")
    var result = List[UInt8](capacity=size)
    var acc = 0
    var bits = 0
    for i in range(end):
        acc = (acc << 5) | _digit(Int(data[i]))
        bits += 5
        if bits >= 8:
            bits -= 8
            result.append(UInt8(acc >> bits))
            acc &= (1 << bits) - 1
    if acc:
        raise Error("nonzero Base32 padding bits")
    return result^
