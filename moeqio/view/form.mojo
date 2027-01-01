"""Render plain labels and initial values; submit handling belongs to the caller."""

from moeqio.view import escape_double_quoted_attr, escape_text


@fieldwise_init
struct TextField(Copyable, Movable):
    """Text field with label, initial_value."""

    var label: String
    """Label for TextField."""
    var initial_value: String
    """Initial value for TextField."""


def render_text_form(fields: List[TextField]) raises -> String:
    """Return a form fragment in field order, with native implicit labels.

    Args:
        fields: Fields (List[TextField]).

    Returns:
        The String result of `render_text_form`.

    Raises:
        Propagates errors from the underlying form operations.
    """
    return _render_text_form[False](fields)


def render_imported_text_form(fields: List[TextField]) raises -> String:
    """Render imported UTF-8 as plain form data with Go's parsed HTML semantics.

    Args:
        fields: Fields (List[TextField]).

    Returns:
        The String result of `render_imported_text_form`.

    Raises:
        Propagates errors from the underlying form operations.
    """
    return _render_text_form[True](fields)


def _import_text(value: String) -> String:
    # Normalize source newlines before the strict encoder preserves any CR.
    return value.replace("\x00", "�").replace("\r\n", "\n").replace("\r", "\n")


def _render_text_form[imported: Bool](fields: List[TextField]) raises -> String:
    var html = String('<form method="post" action="/form">')
    for i in range(len(fields)):
        html += "<label>"
        comptime if imported:
            html += escape_text(_import_text(fields[i].label))
        else:
            html += escape_text(fields[i].label)
        html += '<input type="text" name="field'
        html += String(i)
        html += '" value="'
        comptime if imported:
            html += escape_double_quoted_attr(
                _import_text(fields[i].initial_value)
            )
        else:
            html += escape_double_quoted_attr(fields[i].initial_value)
        html += '"></label>'
    html += '<button type="submit">Submit</button></form>'
    return html^
