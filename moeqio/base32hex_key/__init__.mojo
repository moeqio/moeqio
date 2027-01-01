"""Fixed-width, canonical RFC 4648 section 7 index keys."""
from moeqio.codec.base32 import encode_base32, decode_base32


def encoded_width(width: Int, raw: Bool = False) raises -> Int:
    """Encoded width for base32hex key.

    Args:
        width: Width (Int).
        raw: Raw (Bool). Defaults to False.

    Returns:
        The Int result of `encoded_width`.

    Raises:
        Reported failures include: key width must be positive; encoded key width overflow.
    """
    if width <= 0:
        raise Error("key width must be positive")
    var groups = width // 5 + Int(width % 5 != 0)
    if groups > Int.max // 8:
        raise Error("encoded key width overflow")
    if raw:
        return (width // 5) * 8 + ((width % 5) * 8 + 4) // 5
    return groups * 8


def export_key[
    o: Origin[mut=False]
](data: Span[UInt8, o], width: Int, raw: Bool = False) raises -> List[UInt8]:
    """Export key for base32hex key.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        data: Data (Span[UInt8, o]).
        width: Width (Int).
        raw: Raw (Bool). Defaults to False.

    Returns:
        The List[UInt8] result of `export_key`.

    Raises:
        Reported failures include: wrong binary key width.
    """
    if len(data) != width:
        raise Error("wrong binary key width")
    var field = encode_base32(data, width, encoded_width(width))
    if raw:
        while field[len(field) - 1] == 61:
            _ = field.pop()
    var alphabet = String("0123456789ABCDEFGHIJKLMNOPQRSTUV")
    for i in range(len(field)):
        var c = Int(field[i])
        if c != 61:
            var digit = c - 65 if c >= 65 else c - 50 + 26
            field[i] = alphabet.as_bytes()[digit]
    return field^


def import_key[
    o: Origin[mut=False]
](field: Span[UInt8, o], width: Int, raw: Bool = False) raises -> List[UInt8]:
    """Import key for base32hex key.

    Parameters:
        o: Origin of the borrowed storage.

    Args:
        field: Field (Span[UInt8, o]).
        width: Width (Int).
        raw: Raw (Bool). Defaults to False.

    Returns:
        The List[UInt8] result of `import_key`.

    Raises:
        Reported failures include: wrong encoded key width; invalid Base32hex digit; wrong decoded key width.
    """
    var size = encoded_width(width)
    if len(field) != encoded_width(width, raw):
        raise Error("wrong encoded key width")
    var standard = List[UInt8](capacity=size)
    var alphabet = String("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    for byte in field:
        var c = Int(byte)
        if 48 <= c <= 57:
            standard.append(alphabet.as_bytes()[c - 48])
        elif 65 <= c <= 86:
            standard.append(alphabet.as_bytes()[c - 65 + 10])
        elif c == 61 and not raw:
            standard.append(61)
        else:
            raise Error("invalid Base32hex digit")
    while len(standard) < size:
        standard.append(61)
    var data = decode_base32(Span(standard), size, width)
    if len(data) != width:
        raise Error("wrong decoded key width")
    return data^
