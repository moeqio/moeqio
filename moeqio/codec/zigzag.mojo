"""Protobuf sint64 payloads (ZigZag followed by an unsigned varint)."""

from moeqio.codec.varint import decode_uvarint, encode_uvarint


@fieldwise_init
struct Sint64Result(Copyable, Movable):
    """Sint64result with value, n."""

    var value: Int64  # zero on failure
    """Zero on failure."""
    var n: Int  # positive prefix length, zero incomplete, negative overflow
    """Positive prefix length, zero incomplete, negative overflow."""


def encode_sint64(value: Int64) -> List[UInt8]:
    """Return the shortest payload, without a field tag.

    Args:
        value: Value (Int64).

    Returns:
        The List[UInt8] result of `encode_sint64`.
    """
    # Complement before converting: even Int64.min needs no signed negation.
    if value < 0:
        return encode_uvarint((UInt64(~value) << 1) | 1)
    return encode_uvarint(UInt64(value) << 1)


def decode_sint64[o: Origin[mut=False]](data: Span[UInt8, o]) -> Sint64Result:
    """Decode one prefix; preserve the unsigned decoder's status and width.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).

    Returns:
        The Sint64Result result of `decode_sint64`.
    """
    var raw = decode_uvarint(data)
    if raw.n <= 0:
        return Sint64Result(0, raw.n)
    var half = Int64(raw.value >> 1)
    return Sint64Result(~half if (raw.value & 1) != 0 else half, raw.n)
