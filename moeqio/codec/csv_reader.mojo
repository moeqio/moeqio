"""Byte-oriented offline CSV. No file, encoding, or schema dependencies."""

comptime MAX_INPUT = 1 << 20
"""Max input for csv reader."""
comptime MAX_RECORD = 16384  # Raw bytes, including any record terminator.
"""Raw bytes, including any record terminator."""
comptime MAX_FIELD = 4096  # Decoded bytes.
"""Decoded bytes."""
comptime MAX_COLUMNS = 64
"""Max columns for csv reader."""


def _fail(reason: String, pos: Int) -> Error:
    return Error(String(reason, " at byte ", pos))


def read_record(
    data: Span[UInt8, _], mut offset: Int, *, tsv: Bool = False
) raises -> List[List[UInt8]]:
    """Read one owned row. Empty result means EOF. Errors leave offset unchanged.

    Args:
        data: Data (Span[UInt8, _]).
        offset: Offset (Int).
        tsv: Tsv (Bool). Defaults to False.

    Returns:
        The List[List[UInt8]] result of `read_record`.

    Raises:
        Propagates errors from the underlying csv reader operations.
    """
    if len(data) > MAX_INPUT:
        raise _fail("input limit", MAX_INPUT)
    if offset < 0 or offset > len(data):
        raise _fail("invalid offset", offset)
    var row = List[List[UInt8]]()
    if offset == len(data):
        return row^
    var pos = offset
    var field = List[UInt8]()
    var quoted = False
    var closed = False
    var separator = UInt8(9 if tsv else 44)
    while pos < len(data):
        if pos - offset == MAX_RECORD:
            raise _fail("record limit", pos)
        var b = data[pos]
        pos += 1
        if quoted:
            if b == 34:
                quoted = False
                closed = True
                continue
        elif b == separator:
            if len(row) + 1 == MAX_COLUMNS:
                raise _fail("column limit", pos - 1)
            row.append(field^)
            field = List[UInt8]()
            closed = False
            continue
        elif b == 10 or b == 13:
            if b == 13:
                if pos == len(data):
                    raise _fail("truncated CRLF", pos)
                if pos - offset == MAX_RECORD:
                    raise _fail("record limit", pos)
                if data[pos] != 10:
                    raise _fail("expected LF", pos)
                pos += 1
            break
        elif b == 34:
            if closed:
                closed = False
                quoted = True  # Second half of a doubled quote: append it.
            elif not field:
                quoted = True
                continue
            else:
                raise _fail("unexpected quote", pos - 1)
        elif closed:
            raise _fail("data after quote", pos - 1)
        if len(field) == MAX_FIELD:
            raise _fail("field limit", pos - 1)
        field.append(b)
    if quoted:
        raise _fail("truncated quoted field", pos)
    row.append(field^)
    offset = pos
    return row^


def read_optional_record(
    data: Span[UInt8, _], mut offset: Int, *, tsv: Bool = False
) raises -> Optional[List[List[UInt8]]]:
    """Absent at EOF; a bare terminator yields a present, zero-field row.

    Args:
        data: Data (Span[UInt8, _]).
        offset: Offset (Int).
        tsv: Tsv (Bool). Defaults to False.

    Returns:
        The Optional[List[List[UInt8]]] result of `read_optional_record`.

    Raises:
        Propagates errors from the underlying csv reader operations.
    """
    var start = offset
    var row = read_record(data, offset, tsv=tsv)
    if not row:
        return None
    if data[start] == 10 or data[start] == 13:
        return List[List[UInt8]]()
    return row^
