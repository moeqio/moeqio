"""Single RFC 9110 byte-range selection, independent of transport and storage."""


@fieldwise_init
struct Selection(Copyable, Movable):
    """Selection with status, start, stop."""

    var status: Int
    """Status for Selection."""
    var start: Int
    """Start for Selection."""
    var stop: Int  # exclusive
    """Exclusive."""

    def content_range(self, size: Int) -> String:
        """Content range for Selection.

        Args:
            size: Size (Int).

        Returns:
            The String result of `content_range`.
        """
        if self.status == 416:
            return String("bytes */", size)
        if self.status == 206:
            return String("bytes ", self.start, "-", self.stop - 1, "/", size)
        return ""


def _digits(text: String) raises -> String:
    var first = 0
    for b in text.as_bytes():
        if b < 48 or b > 57:
            raise Error("expected decimal range offset")
    while first + 1 < len(text.as_bytes()) and text.as_bytes()[first] == 48:
        first += 1
    return String(text[byte=first:])


def _less(a: String, b: String) -> Bool:
    if len(a.as_bytes()) != len(b.as_bytes()):
        return len(a.as_bytes()) < len(b.as_bytes())
    return a < b


def _bounded(digits: String, size: Int) raises -> Int:
    return Int(digits) if _less(digits, String(size)) else size


def select_range(field: String, size: Int) raises -> Selection:
    """Select one range. Invalid syntax raises; unsatisfiable returns 416.

    Args:
        field: Field (String).
        size: Size (Int).

    Returns:
        The Selection result of `select_range`.

    Raises:
        Reported failures include: expected bytes range; expected byte-range separator; empty byte range; reversed byte range.
    """
    if size < 0 or not field.lower().startswith("bytes="):
        raise Error("expected bytes range")
    var dash = field.find("-").or_else(-1)
    if dash < 6:
        raise Error("expected byte-range separator")
    var left = _digits(String(field[byte=6:dash]))
    var right = _digits(String(field[byte = dash + 1 :]))
    if not left:
        if not right:
            raise Error("empty byte range")
        var count = _bounded(right, size)
        if count == 0:
            return Selection(416, 0, 0)
        return Selection(206, size - count, size)
    if right and _less(right, left):
        raise Error("reversed byte range")
    var start = _bounded(left, size)
    if start == size:
        return Selection(416, 0, 0)
    var stop = size
    if right:
        stop = _bounded(right, size - 1) + 1
    return Selection(206, start, stop)