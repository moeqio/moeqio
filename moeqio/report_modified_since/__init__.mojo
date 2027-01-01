"""GET validators for live reports and fixed snapshots (IMF-fixdate, whole seconds)."""
from moeqio.codec.hex_bytes import encode_hex
from moeqio.conditional_report import MAX_REPORT_BYTES, _weak_match

comptime LAST_MODIFIED = "Sun, 06 Nov 1994 08:49:37 GMT"
"""Last modified for report modified since."""


def _digits(text: String, start: Int, count: Int) -> Int:
    var n = 0
    for i in range(start, start + count):
        var digit = Int(text.as_bytes()[i]) - 48
        if digit < 0 or digit > 9:
            return -1
        n = 10 * n + digit
    return n


comptime MONTHS = "JanFebMarAprMayJunJulAugSepOctNovDec"
"""Months for report modified since."""
comptime WEEKDAYS = "MonTueWedThuFriSatSun"
"""Weekdays for report modified since."""


def _days_before(year: Int) -> Int:
    var y = year - 1
    return 365 * y + y // 4 - y // 100 + y // 400


def _month_length(year: Int, m: Int) -> Int:
    if m == 1:
        return (
            29 if year % 4 == 0 and (year % 100 != 0 or year % 400 == 0) else 28
        )
    return 30 if m == 3 or m == 5 or m == 8 or m == 10 else 31


def _two(n: Int) -> String:
    return String(n // 10, n % 10)


def http_date(seconds: Int) raises -> String:
    """Format Unix seconds as a locale-independent UTC IMF-fixdate.

    Args:
        seconds: Seconds (Int).

    Returns:
        The String result of `http_date`.

    Raises:
        Reported failures include: mtime outside IMF-fixdate range.
    """
    var days = seconds // 86400 + _days_before(1970)
    if days < 0 or days >= _days_before(10000):
        raise Error("mtime outside IMF-fixdate range")
    var w = days % 7 * 3
    var year = 1
    var end = 10000
    while year + 1 < end:
        var mid = (year + end) // 2
        if _days_before(mid) <= days:
            year = mid
        else:
            end = mid
    days -= _days_before(year)
    var m = 0
    while days >= _month_length(year, m):
        days -= _month_length(year, m)
        m += 1
    var t = seconds % 86400
    return String(
        String(WEEKDAYS)[byte = w : w + 3],
        ", ",
        _two(days + 1),
        " ",
        String(MONTHS)[byte = 3 * m : 3 * m + 3],
        " ",
        _two(year // 100),
        _two(year % 100),
        " ",
        _two(t // 3600),
        ":",
        _two(t // 60 % 60),
        ":",
        _two(t % 60),
        " GMT",
    )


def _timestamp(s: String) -> Int:
    # Gregorian days since 0001-01-01 (Monday), then seconds within day.
    if len(s.as_bytes()) != 29:
        return -1
    var b = s.as_bytes()
    for c in b:
        if c > 127:
            return -1
    if (
        b[3] != 44
        or b[4] != 32
        or b[7] != 32
        or b[11] != 32
        or b[16] != 32
        or b[19] != 58
        or b[22] != 58
        or String(s[byte=25:]) != " GMT"
    ):
        return -1
    var year = _digits(s, 12, 4)
    var day = _digits(s, 5, 2)
    var hour = _digits(s, 17, 2)
    var minute = _digits(s, 20, 2)
    var second = _digits(s, 23, 2)
    if (
        year < 1
        or day < 1
        or hour < 0
        or hour > 23
        or minute < 0
        or minute > 59
        or second < 0
        or second > 59
    ):
        return -1
    var days = _days_before(year)
    var months = String(MONTHS)
    var weekdays = String(WEEKDAYS)
    for m in range(12):
        var size = _month_length(year, m)
        if s[byte=8:11] == months[byte = 3 * m : 3 * m + 3]:
            days += day - 1
            var w = (days % 7) * 3
            if day > size or s[byte=0:3] != weekdays[byte = w : w + 3]:
                return -1
            return ((days * 24 + hour) * 60 + minute) * 60 + second
        days += size
    return -1


def conditional_get(
    body: List[UInt8], condition: Optional[String], since: Optional[String]
) raises -> List[UInt8]:
    """Conditional get for report modified since.

    Args:
        body: Body (List[UInt8]).
        condition: Condition (Optional[String]).
        since: Since (Optional[String]).

    Returns:
        The List[UInt8] result of `conditional_get`.

    Raises:
        Propagates errors from the underlying report modified since operations.
    """
    return conditional_get(body, condition, since, String(LAST_MODIFIED))


def conditional_get(
    body: List[UInt8],
    condition: Optional[String],
    since: Optional[String],
    modified: String,
) raises -> List[UInt8]:
    """Use the supplied IMF-fixdate for this representation.

    Args:
        body: Body (List[UInt8]).
        condition: Condition (Optional[String]).
        since: Since (Optional[String]).
        modified: Modified (String).

    Returns:
        The List[UInt8] result of `conditional_get`.

    Raises:
        Reported failures include: invalid report modification date.
    """
    var stamp = _timestamp(modified)
    if stamp < 0:
        raise Error("invalid report modification date")
    var hex = encode_hex(Span(body), MAX_REPORT_BYTES, 2 * MAX_REPORT_BYTES)
    var tag = String('"', String(from_utf8=hex), '"')
    var matched = False
    if condition:
        matched = _weak_match(condition.value(), tag)
    elif since:
        matched = _timestamp(since.value()) >= stamp
    var head = String("HTTP/1.1 304 Not Modified\r\n") if matched else String(
        "HTTP/1.1 200 OK\r\nContent-Length: ", len(body), "\r\n"
    )
    head += String(
        "Last-Modified: ",
        modified,
        "\r\nETag: ",
        tag,
        "\r\nConnection: close\r\n\r\n",
    )
    var wire = List[UInt8]()
    for b in head.as_bytes():
        wire.append(b)
    if not matched:
        for b in body:
            wire.append(b)
    return wire^
