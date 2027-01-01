"""Decimal bound: parse_decimal."""


def parse_decimal(
    token: Span[UInt8, _], ceiling: UInt64, allow_leading_zeros: Bool
) raises -> UInt64:
    """Parse one nonempty ASCII decimal token, up to the inclusive ceiling.

    Args:
        token: ASCII bytes without a sign or whitespace.
        ceiling: Largest allowed value.
        allow_leading_zeros: Permit zero padding on multi-digit tokens.

    Returns:
        The parsed unsigned integer.

    Raises:
        If the token is malformed or exceeds the ceiling.
    """
    if not len(token):
        raise Error("empty decimal token")
    if not allow_leading_zeros and len(token) > 1 and token[0] == 48:
        raise Error("leading zero")

    # Split the ceiling so neither the check nor the accumulation can wrap.
    var quotient = ceiling // 10
    var remainder = ceiling % 10
    var value: UInt64 = 0
    for byte in token:
        if byte < 48 or byte > 57:
            raise Error("expected ASCII decimal digit")
        var digit = UInt64(byte - 48)
        if value > quotient or (value == quotient and digit > remainder):
            raise Error("decimal exceeds ceiling")
        value = value * 10 + digit
    return value
