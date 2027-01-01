"""Canonical, unpadded RFC 4648 URL-safe Base64."""


def _sextet(byte: UInt8) raises -> Int:
    var c = Int(byte)
    if 65 <= c <= 90:
        return c - 65
    if 97 <= c <= 122:
        return c - 97 + 26
    if 48 <= c <= 57:
        return c - 48 + 52
    if c == 45:  # -
        return 62
    if c == 95:  # _
        return 63
    raise Error("invalid Base64url character")


def decode_base64url[
    o: Origin[mut=False]
](data: Span[UInt8, o], max_input: Int, max_output: Int) raises -> List[UInt8]:
    """Return owned bytes or raise without publishing a prefix. Limits are inclusive.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).
        max_input: Max input (Int).
        max_output: Max output (Int).

    Returns:
        The List[UInt8] result of `decode_base64url`.

    Raises:
        Reported failures include: negative Base64url limit; Base64url input limit exceeded; incomplete Base64url token; Base64url output limit exceeded; nonzero unused Base64url bits.
    """
    var n = len(data)
    if max_input < 0 or max_output < 0:
        raise Error("negative Base64url limit")
    if n > max_input:
        raise Error("Base64url input limit exceeded")
    var tail = n % 4
    if tail == 1:
        raise Error("incomplete Base64url token")
    var size = (n // 4) * 3 + (tail * 6) // 8
    if size > max_output:
        raise Error("Base64url output limit exceeded")
    var result = List[UInt8](capacity=size)
    var pending = 0
    var bits = 0
    for byte in data:
        pending = (pending << 6) | _sextet(byte)
        bits += 6
        if bits >= 8:
            bits -= 8
            result.append(UInt8(pending >> bits))
            pending &= (1 << bits) - 1
    if pending != 0:
        raise Error("nonzero unused Base64url bits")
    return result^
