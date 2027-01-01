"""Encoding for two plain HTML text contexts; neither function adds delimiters."""


def escape_text(value: String) raises -> String:
    """Encode a normal element's text content, never raw text or markup.

    Args:
        value: Value (String).

    Returns:
        The String result of `escape_text`.

    Raises:
        Reported failures include: HTML cannot represent U+0000.
    """
    if "\x00" in value:
        raise Error("HTML cannot represent U+0000")
    # Ampersand first: entity-looking input is data, not pre-escaped HTML.
    return (
        value.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace("\r", "&#13;")
    )


def escape_double_quoted_attr(value: String) raises -> String:
    """Encode inside an already double-quoted plain-text attribute.

    Args:
        value: Value (String).

    Returns:
        The String result of `escape_double_quoted_attr`.

    Raises:
        Propagates errors from the underlying view operations.
    """
    return escape_text(value).replace('"', "&quot;")
