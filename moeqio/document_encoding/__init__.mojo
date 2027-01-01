"""Bounded encoding import for JSON documents (syntax is checked by the caller)."""


def _unit(data: List[UInt8], pos: Int, little: Bool) -> Int:
    var a = Int(data[pos])
    var b = Int(data[pos + 1])
    return a + (b << 8) if little else (a << 8) + b


def import_document(
    var data: List[UInt8], max_output: Int
) raises -> List[UInt8]:
    """Transcode BOM-tagged UTF-16; pass untagged bytes to the UTF-8 checker.

    Args:
        data: Data (List[UInt8]) transferred to the callee.
        max_output: Max output (Int).

    Returns:
        The List[UInt8] result of `import_document`.

    Raises:
        Reported failures include: UTF-32 is not supported; decoded document exceeds limit; invalid UTF-16 length or budget; incomplete surrogate pair; expected low surrogate.
    """
    var n = len(data)
    if n >= 4:
        var first = _unit(data, 0, False)
        var second = _unit(data, 2, False)
        if (first == 0xFFFE and second == 0) or (
            first == 0 and second == 0xFEFF
        ):
            raise Error("UTF-32 is not supported")
    var bom = _unit(data, 0, False) if n >= 2 else 0
    if bom != 0xFFFE and bom != 0xFEFF:
        if n > max_output:
            raise Error("decoded document exceeds limit")
        return data^
    if n % 2 or max_output < 0:
        raise Error("invalid UTF-16 length or budget")
    var little = bom == 0xFFFE
    var output = List[UInt8]()
    var pos = 2
    while pos < n:
        var scalar = _unit(data, pos, little)
        pos += 2
        if 0xD800 <= scalar <= 0xDBFF:
            if pos == n:
                raise Error("incomplete surrogate pair")
            var low = _unit(data, pos, little)
            pos += 2
            if not 0xDC00 <= low <= 0xDFFF:
                raise Error("expected low surrogate")
            scalar = 0x10000 + ((scalar - 0xD800) << 10) + low - 0xDC00
        elif 0xDC00 <= scalar <= 0xDFFF:
            raise Error("unpaired low surrogate")
        var encoded = chr(scalar)
        if len(encoded.as_bytes()) > max_output - len(output):
            raise Error("decoded document exceeds limit")
        for byte in encoded.as_bytes():
            output.append(byte)
    return output^
