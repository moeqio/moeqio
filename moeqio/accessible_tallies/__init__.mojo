"""Accessible tallies: render_tallies."""

from moeqio.view import escape_text

comptime MAX_INPUT = 65536
"""Max input for accessible tallies."""
comptime MAX_ROWS = 256
"""Max rows for accessible tallies."""
comptime MAX_LABEL = 4096
"""Max label for accessible tallies."""


def _decimal(data: Span[UInt8, _], mut pos: Int, limit: Int) raises -> Int:
    var start = pos
    var value = 0
    while pos < len(data) and 48 <= Int(data[pos]) <= 57:
        value = value * 10 + Int(data[pos]) - 48
        if value > limit:
            raise Error("number exceeds limit")
        pos += 1
    if start == pos or pos == len(data) or data[pos] != 58:
        raise Error("expected decimal followed by colon")
    pos += 1
    return value


def render_tallies(data: Span[UInt8, _]) raises -> String:
    """Render a standalone, progressively enhanced static-report tally table.

    Args:
        data: Data (Span[UInt8, _]).

    Returns:
        The String result of `render_tallies`.

    Raises:
        Reported failures include: input exceeds 65536 bytes.
    """
    if len(data) > MAX_INPUT:
        raise Error("input exceeds 65536 bytes")
    var html = String(
        """<!doctype html><html lang="en"><meta charset="utf-8">
<title>Tallies</title><table><caption>Tallies</caption>
<thead><tr><th scope="col">Label</th><th id="tally" scope="col">Tally</th></tr></thead>
<tbody>"""
    )
    var pos = 0
    var rows = 0
    while pos < len(data):
        if rows == MAX_ROWS:
            raise Error("too many rows")
        var count = _decimal(data, pos, 999999999)
        var size = _decimal(data, pos, MAX_LABEL)
        if size >= len(data) - pos or data[pos + size] != 10:
            raise Error("expected label bytes and newline")
        var label = String(from_utf8=data[pos : pos + size])
        html += (
            "<tr><td>"
            + escape_text(label)
            + "</td><td>"
            + String(count)
            + "</td></tr>"
        )
        pos += size + 1
        rows += 1
    html += """</tbody></table><script>
const header = document.getElementById('tally');
const body = document.querySelector('tbody');
const button = document.createElement('button');
button.type = 'button';
button.textContent = header.textContent;
header.replaceChildren(button);
header.setAttribute('aria-sort', 'none');
button.addEventListener('click', () => {
    const desc = header.getAttribute('aria-sort') !== 'descending';
    const rows = Array.from(body.rows);
    rows.sort((a, b) => (Number(a.cells[1].textContent) - Number(b.cells[1].textContent)) * (desc ? -1 : 1));
    body.append(...rows);
    header.setAttribute('aria-sort', desc ? 'descending' : 'ascending');
});
</script></html>"""
    return html^
