"""Unsigned 64-bit base-128 integers, compatible with Go binary.Uvarint."""


@fieldwise_init
struct UvarintResult(Copyable, Movable):
    """Width n: positive consumed width, zero incomplete, negative overflow position.
    """

    var value: UInt64  # zero on failure
    """Zero on failure."""
    var n: Int
    """N for UvarintResult."""


def decode_uvarint[o: Origin[mut=False]](data: Span[UInt8, o]) -> UvarintResult:
    """Decode one prefix without retaining the span. Accept non-minimal forms.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).

    Returns:
        The UvarintResult result of `decode_uvarint`.
    """
    var value = UInt64(0)
    for i in range(min(len(data), 10)):
        var byte = data[i]
        if i == 9:
            if byte >= 128:
                break
            if byte > 1:
                return UvarintResult(0, -10)
        value |= UInt64(byte & 127) << UInt64(7 * i)
        if byte < 128:
            return UvarintResult(value, i + 1)
    # Go reports ten continuation bytes as incomplete until byte eleven exists.
    return UvarintResult(0, -11 if len(data) > 10 else 0)


def encode_uvarint(var value: UInt64) -> List[UInt8]:
    """Return the shortest encoding (one to ten owned bytes).

    Args:
        value: Value (UInt64) transferred to the callee.

    Returns:
        The List[UInt8] result of `encode_uvarint`.
    """
    var result = List[UInt8](capacity=10)
    while value >= 128:
        result.append(UInt8(value & 127) | 128)
        value >>= 7
    result.append(UInt8(value))
    return result^
