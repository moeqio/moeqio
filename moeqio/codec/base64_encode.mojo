"""Standard-alphabet RFC 4648 Base64, without line breaks."""


def encode_base64[
    o: Origin[mut=False]
](data: Span[UInt8, o], max_input: Int, max_output: Int) raises -> List[UInt8]:
    """Encode base64 for base64 encode.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).
        max_input: Max input (Int).
        max_output: Max output (Int).

    Returns:
        The List[UInt8] result of `encode_base64`.

    Raises:
        Propagates errors from the underlying base64 encode operations.
    """
    return _encode(data, max_input, max_output, True)


def encode_base64_raw_standard[
    o: Origin[mut=False]
](data: Span[UInt8, o], max_input: Int, max_output: Int) raises -> List[UInt8]:
    """Encode base64 raw standard for base64 encode.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).
        max_input: Max input (Int).
        max_output: Max output (Int).

    Returns:
        The List[UInt8] result of `encode_base64_raw_standard`.

    Raises:
        Propagates errors from the underlying base64 encode operations.
    """
    return _encode(data, max_input, max_output, False)


def _encode[
    o: Origin[mut=False]
](
    data: Span[UInt8, o], max_input: Int, max_output: Int, padded: Bool
) raises -> List[UInt8]:
    """Borrow one binary field and return owned ASCII bytes. Limits are inclusive.
    """
    var n = len(data)
    if max_input < 0 or max_output < 0:
        raise Error("negative Base64 limit")
    if n > max_input:
        raise Error("Base64 input limit exceeded")
    var groups = n // 3
    var tail = n % 3
    if tail != 0:
        tail = 4 if padded else tail + 1
    if tail > max_output or groups > (max_output - tail) // 4:
        raise Error("Base64 output limit exceeded")
    var result = List[UInt8](capacity=groups * 4 + tail)
    var alphabet = (
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        .as_bytes()
    )
    for i in range(0, n, 3):
        var remaining = n - i
        var a = Int(data[i])
        var b = Int(data[i + 1]) if remaining >= 2 else 0
        var c = Int(data[i + 2]) if remaining >= 3 else 0
        result.append(alphabet[a >> 2])
        result.append(alphabet[((a & 3) << 4) | (b >> 4)])
        if remaining >= 2 or padded:
            result.append(
                alphabet[((b & 15) << 2) | (c >> 6)] if remaining
                >= 2 else UInt8(61)
            )
        if remaining >= 3 or padded:
            result.append(alphabet[c & 63] if remaining >= 3 else UInt8(61))
    return result^
