"""Private two-label counter sample encoder; not a full exposition format."""
from .local import CounterSeries


def _check_identifier(name: String) raises:
    var bytes = name.as_bytes()
    if not (1 <= len(bytes) <= 64):
        raise Error("identifier must be 1 to 64 ASCII bytes")
    for i in range(len(bytes)):
        var c = Int(bytes[i])
        if not (
            65 <= c <= 90
            or 97 <= c <= 122
            or c == 95
            or (i > 0 and 48 <= c <= 57)
        ):
            raise Error("invalid counter text identifier")


def _escaped(value: String) -> String:
    return value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def counter_sample_text(
    name: String,
    label: String,
    row: CounterSeries,
    context_label: String,
    context: String,
) raises -> String:
    """Return one complete LF-terminated sample (at most 479 bytes)."""
    _check_identifier(name)
    _check_identifier(label)
    _check_identifier(context_label)
    if label == context_label:
        raise Error("duplicate label name")
    if len(row.key.as_bytes()) > 64 or len(context.as_bytes()) > 64:
        raise Error("label value exceeds 64 UTF-8 bytes")
    return (
        name
        + "{"
        + label
        + '="'
        + _escaped(row.key)
        + '",'
        + context_label
        + '="'
        + _escaped(context)
        + '"} '
        + String(row.count)
        + "\n"
    )
