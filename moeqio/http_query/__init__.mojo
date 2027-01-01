"""Inspect a raw request target without decoding or normalizing its path."""
from moeqio.codec.form_urlencoded import FormPair, decode_form


def query_fields(target: String) raises -> Optional[List[FormPair]]:
    """None without '?'; otherwise owned, ordered pairs under decode_form's limits.

    Args:
        target: Target (String).

    Returns:
        The Optional[List[FormPair]] result of `query_fields`.

    Raises:
        Propagates errors from the underlying http query operations.
    """
    var sep = target.find("?").or_else(-1)
    if sep < 0:
        return None
    return decode_form(target.as_bytes()[sep + 1 :])