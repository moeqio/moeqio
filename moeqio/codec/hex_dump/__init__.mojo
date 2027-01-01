"""One-way aligned inspection of bounded binary fields."""


def dump_hex[o: Origin[mut=False]](data: Span[UInt8, o]) raises -> List[UInt8]:
    """Dump hex for hex dump.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).

    Returns:
        The List[UInt8] result of `dump_hex`.

    Raises:
        Reported failures include: hex dump input limit exceeded.
    """
    if len(data) > 65536:
        raise Error("hex dump input limit exceeded")
    var digits = String("0123456789abcdef")
    var alphabet = digits.as_bytes()
    # Each row uses 63 framing bytes plus its actual printable column.
    var rows = (len(data) + 15) // 16
    var result = List[UInt8](capacity=rows * 63 + len(data))
    for offset in range(0, len(data), 16):
        var width = min(16, len(data) - offset)
        for i in range(8):
            result.append(alphabet[(offset >> (4 * (7 - i))) & 15])
        result.append(32)
        result.append(32)
        for i in range(16):
            if i == 8:
                result.append(32)
            if i < width:
                var byte = data[offset + i]
                result.append(alphabet[Int(byte >> 4)])
                result.append(alphabet[Int(byte & 15)])
            else:
                result.append(32)
                result.append(32)
            result.append(32)
        result.append(32)
        result.append(124)  # |
        for i in range(width):
            var byte = data[offset + i]
            result.append(byte if 32 <= Int(byte) <= 126 else 46)
        result.append(124)
        result.append(10)
    return result^
