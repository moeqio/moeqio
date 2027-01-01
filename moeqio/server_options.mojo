"""Opt-in, one complete HTTP/1.1 request; no socket or router dependency."""
from moeqio.http_wire import RequestDecoder, WireRequest


def decode(
    wire: Span[UInt8, _], max_header_bytes: Int, max_body_bytes: Int
) raises -> WireRequest:
    """Decode for server options.

    Args:
        wire: Wire (Span[UInt8, _]).
        max_header_bytes: Max header bytes (Int).
        max_body_bytes: Max body bytes (Int).

    Returns:
        The WireRequest result of `decode`.

    Raises:
        Propagates errors from the underlying server options operations.
    """
    var decoder = RequestDecoder(
        max_header_bytes, max_body_bytes, allow_server_options=True
    )
    _ = decoder.feed(wire)
    return decoder^.finish()


def server_response(
    request: WireRequest, advertised: List[String]
) raises -> Optional[String]:
    """None means normal resource dispatch; never consult a path for '*'.

    Args:
        request: Request (WireRequest).
        advertised: Advertised (List[String]).

    Returns:
        The Optional[String] result of `server_response`.

    Raises:
        Reported failures include: asterisk-form requires OPTIONS; empty advertised method; expected uppercase ASCII method.
    """
    if request.target != "*":
        return None
    if request.method != "OPTIONS":
        raise Error("asterisk-form requires OPTIONS")
    var methods: List[String] = ["OPTIONS"]
    for method in advertised:
        if not method:
            raise Error("empty advertised method")
        for b in method.as_bytes():
            if b < 65 or b > 90:
                raise Error("expected uppercase ASCII method")
        if method not in methods:
            methods.append(method.copy())
    sort(methods)
    return String(
        "HTTP/1.1 204 No Content\r\nAllow: ",
        String(", ").join(methods),
        "\r\nConnection: close\r\n\r\n",
    )
