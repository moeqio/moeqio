"""Checked fixed-width unsigned integer prefixes on borrowed wire bytes."""

from std.sys.info import Endian
from std.sys import size_of


def read_uint[
    d: DType, order: Endian, o: Origin[mut=False]
](src: Span[UInt8, o],) -> Optional[Scalar[d]]:
    """Read the first field, or return None if fewer than its width remain.

    Parameters:
        d: D (DType).
        order: Order (Endian).
        o: Origin of the borrowed storage.

    Args:
        src: Src (Span[UInt8, o]).

    Returns:
        The Optional[Scalar[d]] result of `read_uint`.
    """
    comptime assert d == .uint16 or d == .uint32 or d == .uint64
    comptime n = size_of[Scalar[d]]()
    if len(src) < n:
        return None
    var field = Array[UInt8, n](fill=0)
    comptime for i in range(n):
        field[i] = src[i]
    return Scalar[d].from_bytes[endian=order](field)


def write_uint[
    d: DType, order: Endian, o: MutOrigin
](dst: Span[UInt8, o], value: Scalar[d],) -> Bool:
    """Write only the first field. Return False without writing if short.

    Parameters:
        d: D (DType).
        order: Order (Endian).
        o: Origin of the borrowed storage.

    Args:
        dst: Dst (Span[UInt8, o]).
        value: Value (Scalar[d]).

    Returns:
        The Bool result of `write_uint`.
    """
    comptime assert d == .uint16 or d == .uint32 or d == .uint64
    comptime n = size_of[Scalar[d]]()
    if len(dst) < n:
        return False
    var field = value.as_bytes[endian=order]()
    comptime for i in range(n):
        dst[i] = field[i]
    return True
