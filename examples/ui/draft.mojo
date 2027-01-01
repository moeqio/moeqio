from moeqio.ui import field


def editor(draft: String, invalid: Bool) raises -> String:
    var html = String(
        '<form method="post" action="/label"><label>Label ',
        field(draft),
        "</label>",
    )
    if invalid:
        html += '<p role="alert">Choose a shorter label.</p>'
    return String(html, '<button type="submit">Save</button></form>')


def main() raises:
    print(editor('"<long>&', True))
    print(editor("ok", False))
