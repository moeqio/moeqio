"""Encode one owned CSV record without text conversion or I/O."""

from moeqio.codec.csv_reader import MAX_COLUMNS, MAX_FIELD, MAX_RECORD


def write_record(
    row: List[List[UInt8]], quote_single_empty: Bool = True
) raises -> List[UInt8]:
    """Borrow the fields and return a new CRLF-terminated record, or raise.

    Args:
        row: Row (List[List[UInt8]]).
        quote_single_empty: Quote single empty (Bool). Defaults to True.

    Returns:
        The List[UInt8] result of `write_record`.

    Raises:
        Reported failures include: empty row; column limit.
    """
    if not row:
        raise Error("empty row")
    if len(row) > MAX_COLUMNS:
        raise Error("column limit")

    # Preflight the exact wire size before allocating the output. Keep only
    # one quote flag per field; no escaped copies or per-byte scratch space.
    var quoted = List[Bool](capacity=len(row))
    var size = len(row) - 1 + 2  # commas and CRLF
    for i in range(len(row)):
        ref field = row[i]
        if len(field) > MAX_FIELD:
            raise Error(String("field limit at column ", i))
        var quote = quote_single_empty and len(row) == 1 and not field
        size += len(field)
        for b in field:
            if b == 34:
                size += 1
                quote = True
            elif b == 44 or b == 13 or b == 10:
                quote = True
        if quote:
            size += 2
        if size > MAX_RECORD:
            raise Error(String("record limit at column ", i))
        quoted.append(quote)

    var data = List[UInt8](capacity=size)
    for i in range(len(row)):
        if i:
            data.append(44)
        if quoted[i]:
            data.append(34)
        for b in row[i]:
            if b == 34:
                data.append(34)
            data.append(b)
        if quoted[i]:
            data.append(34)
    data.append(13)
    data.append(10)
    return data^
