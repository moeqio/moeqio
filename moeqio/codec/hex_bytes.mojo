"""Bounded, whole-field hexadecimal byte conversion."""

from std.base64 import b16decode


def _check_limits(size: Int, max_input: Int, max_output: Int) raises:
    if max_input < 0 or max_output < 0:
        raise Error("negative hex limit")
    if size > max_input:
        raise Error("hex input limit exceeded")


def encode_hex[
    o: Origin[mut=False]
](data: Span[UInt8, o], max_input: Int, max_output: Int) raises -> List[UInt8]:
    """Encode arbitrary bytes as owned lowercase ASCII without a prefix.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).
        max_input: Max input (Int).
        max_output: Max output (Int).

    Returns:
        The List[UInt8] result of `encode_hex`.

    Raises:
        Reported failures include: hex output limit exceeded.
    """
    var n = len(data)
    _check_limits(n, max_input, max_output)
    if n > max_output // 2:  # Check before doubling to avoid overflow.
        raise Error("hex output limit exceeded")
    var digits = String("0123456789abcdef")
    var alphabet = digits.as_bytes()
    var result = List[UInt8](capacity=n * 2)
    for byte in data:
        result.append(alphabet[Int(byte >> 4)])
        result.append(alphabet[Int(byte & 15)])
    return result^


def decode_hex[
    o: Origin[mut=False]
](data: Span[UInt8, o], max_input: Int, max_output: Int) raises -> List[UInt8]:
    """Decode pairs of ASCII hex digits; errors never return a prefix.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).
        max_input: Max input (Int).
        max_output: Max output (Int).

    Returns:
        The List[UInt8] result of `decode_hex`.

    Raises:
        Reported failures include: odd hex length; hex output limit exceeded.
    """
    var n = len(data)
    _check_limits(n, max_input, max_output)
    if n % 2:
        raise Error("odd hex length")
    if n // 2 > max_output:
        raise Error("hex output limit exceeded")
    # Mojo's RFC 4648 decoder accepts uppercase only. Fold just ASCII a-f.
    var normalized = List[UInt8](capacity=n)
    for byte in data:
        normalized.append(byte - 32 if 97 <= Int(byte) <= 102 else byte)
    return b16decode(String(from_utf8=normalized))
