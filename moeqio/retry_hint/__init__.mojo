"""Retry hint: retry_wait_ms."""


def retry_wait_ms(
    method: String, status: Int, delay_seconds: String, remaining_ms: Int
) -> Optional[Int]:
    """Return a wait strictly inside a GET poller's retry-start budget, or None.

    Accept only a 503 with an RFC 9110 delay-seconds field value (ASCII
    digits, not an HTTP-date). This decision does not sleep or replay.

    Args:
        method: HTTP method of the poll request.
        status: Response status code.
        delay_seconds: Retry-After delay in decimal seconds.
        remaining_ms: Time available to start another attempt.

    Returns:
        A delay in milliseconds or None when no retry is advised.
    """
    if (
        method != "GET"
        or status != 503
        or remaining_ms <= 0
        or not delay_seconds
    ):
        return None

    # Bound the decimal accumulator before each multiply, so even conversion
    # to milliseconds cannot overflow or round a late retry into budget.
    var limit = (remaining_ms - 1) // 1000
    var seconds = 0
    for b in delay_seconds.as_bytes():
        if b < 48 or b > 57:
            return None
        var digit = Int(b - 48)
        if seconds > limit // 10 or (
            seconds == limit // 10 and digit > limit % 10
        ):
            return None
        seconds = seconds * 10 + digit
    return seconds * 1000
