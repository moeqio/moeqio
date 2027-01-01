"""RFC 6266 attachment metadata; neither name is a filesystem path."""


def _validate(name: String, ascii_only: Bool) raises:
    if not name:
        raise Error("empty attachment name")
    var prev = UInt8(0)
    for b in name.as_bytes():
        # U+0080..009F are UTF-8 C2 80..9F; continuation bytes alone
        # cannot be rejected because they also occur in printable text.
        if (
            b < 32
            or b == 127
            or (prev == 194 and b >= 128 and b <= 159)
            or b == 47
            or b == 92
            or (ascii_only and b >= 128)
        ):
            raise Error("invalid attachment name")
        prev = b


def attachment_disposition(
    display_name: String, ascii_fallback: String
) raises -> String:
    """Return one ASCII field value, or reject either name before serialization.

    Args:
        display_name: Display name (String).
        ascii_fallback: Ascii fallback (String).

    Returns:
        The String result of `attachment_disposition`.

    Raises:
        Propagates errors from the underlying attachment report operations.
    """
    _validate(display_name, False)
    _validate(ascii_fallback, True)
    var value = String('attachment; filename="')
    for b in ascii_fallback.as_bytes():
        if b == 34:
            value += "\\"
        value += chr(Int(b))
    value += "\"; filename*=UTF-8''"
    var hex = String("0123456789ABCDEF")
    for b in display_name.as_bytes():
        if (
            (b >= 65 and b <= 90)
            or (b >= 97 and b <= 122)
            or (b >= 48 and b <= 57)
            or b == 45
            or b == 46
            or b == 95
            or b == 126
        ):
            value += chr(Int(b))
        else:
            value += "%"
            value += chr(Int(hex.as_bytes()[Int(b) // 16]))
            value += chr(Int(hex.as_bytes()[Int(b) % 16]))
    return value^
