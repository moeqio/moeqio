"""If-Range entity-tag comparison (RFC 9110 §13.1.5); no date validators."""


def matches_if_range(field: String, current_tag: String) -> Bool:
    """Compare parsed field values. Only two identical, strong entity-tags match.

    Args:
        field: Field (String).
        current_tag: Current tag (String).

    Returns:
        The Bool result of `matches_if_range`.
    """
    if field != current_tag:
        return False
    var tag = field.as_bytes()
    if len(tag) < 2 or tag[0] != 34 or tag[len(tag) - 1] != 34:
        return False
    for i in range(1, len(tag) - 1):
        # etagc excludes DQUOTE, space, controls and DEL.
        if tag[i] <= 32 or tag[i] == 34 or tag[i] == 127:
            return False
    return True
