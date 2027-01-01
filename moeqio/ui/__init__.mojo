"""Render HTML fragments with the public view encoders."""

from moeqio.view import escape_text, escape_double_quoted_attr


def heading(value: String) raises -> String:
    """Render raw text once, without interpreting markup.

    Args:
        value: Unescaped user text.

    Returns:
        An h1 element containing escaped text.

    Raises:
        Error: The input contains U+0000.
    """
    return String("<h1>", escape_text(value), "</h1>")


def item(value: String) raises -> String:
    """Render raw text once, without interpreting markup.

    Args:
        value: Unescaped user text.

    Returns:
        A single li element for an enclosing list.

    Raises:
        Error: The input contains U+0000.
    """
    return String("<li>", escape_text(value), "</li>")


def field(value: String) raises -> String:
    """Render raw text once, without interpreting markup.

    Args:
        value: Unescaped user text.

    Returns:
        An input named draft with a double-quoted, escaped value.

    Raises:
        Error: The input contains U+0000.
    """
    return String(
        '<input name="draft" value="', escape_double_quoted_attr(value), '">'
    )
