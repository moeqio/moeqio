"""Stable UTF-16 name ordering for strictly decoded form pairs."""
from moeqio.codec.form_urlencoded import FormPair


def _rank(b: UInt8) -> Int:
    # Valid UTF-8 already sorts by scalar value. UTF-16 places astral
    # scalars (surrogate pairs) before U+E000..FFFF instead. Move the
    # two lead bytes for that BMP range above every valid UTF-8 lead.
    if b == 0xEE or b == 0xEF:
        return 256 + Int(b)
    return Int(b)


def _before(left: String, right: String) -> Bool:
    var a = left.as_bytes()
    var b = right.as_bytes()
    for i in range(min(len(a), len(b))):
        if a[i] != b[i]:
            return _rank(a[i]) < _rank(b[i])
    return len(a) < len(b)


def sorted_form_pairs(pairs: List[FormPair]) -> List[FormPair]:
    """Order decoded pairs by name only, retaining encounters on ties.

    Args:
        pairs: Pairs (List[FormPair]).

    Returns:
        The List[FormPair] result of `sorted_form_pairs`.
    """
    # Decoding caps the input at 256 pairs. Shift indices, not strings.
    var order = List[Int]()
    for i in range(len(pairs)):
        order.append(i)
        var j = i
        while j > 0 and _before(pairs[i].key, pairs[order[j - 1]].key):
            order[j] = order[j - 1]
            j -= 1
        order[j] = i
    var result = List[FormPair]()
    for index in order:
        result.append(pairs[index].copy())
    return result^
