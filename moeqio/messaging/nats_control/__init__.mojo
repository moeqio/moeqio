"""Control framing for a one-shot requester awaiting a MSG."""


comptime PING = "PING\r\n"
"""Ping for nats control."""
comptime PONG = "PONG\r\n"
"""Pong for nats control."""


def leading_ping_bytes(raw: Span[UInt8, _]) -> Int:
    """Count only complete PING lines at the current frame boundary.

    Args:
        raw: Raw (Span[UInt8, _]).

    Returns:
        The Int result of `leading_ping_bytes`.
    """
    var token = String(PING)
    var ping = token.as_bytes()
    var pos = 0
    while len(raw) - pos >= len(ping):
        for i in range(len(ping)):
            if raw[pos + i] != ping[i]:
                return pos
        pos += len(ping)
    return pos
