"""Pure encoder for a bounded loopback HTTP/1.1 request subset."""

comptime MAX_TARGET_BYTES = 4096
"""Max target bytes for http request writer."""
comptime MAX_BODY_BYTES = 65536
"""Max body bytes for http request writer."""


def _hex(b: UInt8) -> Bool:
    return 48 <= Int(b) <= 57 or 65 <= Int(b) <= 70 or 97 <= Int(b) <= 102


def _check_target(target: String) raises:
    var raw = target.as_bytes()
    if (
        not raw
        or len(raw) > MAX_TARGET_BYTES
        or raw[0] != 47
        or target.startswith("//")
    ):
        raise Error("expected bounded origin-form path")
    var i = 0
    while i < len(raw):
        var b = raw[i]
        if b == 37:
            if (
                i + 2 >= len(raw)
                or not _hex(raw[i + 1])
                or not _hex(raw[i + 2])
            ):
                raise Error("invalid percent escape")
            i += 3
            continue
        if not (
            48 <= Int(b) <= 57 or 65 <= Int(b) <= 90 or 97 <= Int(b) <= 122
        ):
            var allowed = False
            for p in String("-._~!$&'()*+,;=:@/?").as_bytes():
                if b == p:
                    allowed = True
                    break
            if not allowed:
                raise Error("invalid raw target byte")
        i += 1


def encode_server_options(port: Int) raises -> List[UInt8]:
    """Probe the loopback server itself rather than a routed resource.

    Args:
        port: Port (Int).

    Returns:
        The List[UInt8] result of `encode_server_options`.

    Raises:
        Reported failures include: expected port 1..65535.
    """
    if port < 1 or port > 65535:
        raise Error("expected port 1..65535")
    var head = String(
        "OPTIONS * HTTP/1.1\r\nHost: 127.0.0.1:",
        port,
        "\r\nConnection: close\r\n\r\n",
    )
    var result = List[UInt8]()
    result.extend(head.as_bytes())
    return result^


def encode_request(
    method: String, target: String, host: String, port: Int, body: List[UInt8]
) raises -> List[UInt8]:
    """Return exactly one request. Only POST may have a nonempty body.

    Args:
        method: HTTP request method.
        target: Target (String).
        host: Host (String).
        port: Port (Int).
        body: Body (List[UInt8]).

    Returns:
        The List[UInt8] result of `encode_request`.

    Raises:
        Reported failures include: unsupported method; invalid body length for method; expected 127.0.0.1 and port 1..65535.
    """
    if method != "GET" and method != "HEAD" and method != "POST":
        raise Error("unsupported method")
    if (method != "POST" and body) or len(body) > MAX_BODY_BYTES:
        raise Error("invalid body length for method")
    if host != "127.0.0.1" or port < 1 or port > 65535:
        raise Error("expected 127.0.0.1 and port 1..65535")
    _check_target(target)
    var head = String(
        method,
        " ",
        target,
        " HTTP/1.1\r\nHost: ",
        host,
        ":",
        port,
        "\r\nContent-Length: ",
        len(body),
        "\r\n\r\n",
    )
    var result = List[UInt8](capacity=len(head.as_bytes()) + len(body))
    for b in head.as_bytes():
        result.append(b)
    for b in body:
        result.append(b)
    return result^
