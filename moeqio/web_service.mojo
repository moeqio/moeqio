"""Web service: dispatch_wire, dispatch_wire, dispatch_wire."""

from moeqio.http_wire import WireRequest, append_response_field, encode_response
from moeqio.router import Router, RouteResult, RouteStatus


from moeqio.web_dispatch import WebResponse


def _lookup(router: Router, request: WireRequest) -> Optional[RouteResult]:
    # Origin-form only, including for manually constructed requests. Keep
    # escapes and plus signs opaque; only lookup drops the query suffix.
    for byte in request.target.as_bytes():
        if byte <= 32 or byte >= 127 or byte == 35:  # whitespace, non-wire byte, #
            return None
    var query = request.target.find("?").or_else(-1)
    try:
        if query < 0:
            return router.route(request.method, request.target)
        return router.route(request.method, String(request.target[byte=:query]))
    except:
        # Router raises on invalid method/path syntax. Never catch a handler.
        return None


def _unmatched(outcome: Optional[RouteResult]) raises -> List[UInt8]:
    if not outcome:
        return encode_response(400, List[UInt8](), 0)
    ref result = outcome.value()
    if result.status == RouteStatus.not_found:
        return encode_response(404, List[UInt8](), 0)
    if result.status == RouteStatus.method_not_allowed:
        # The wire encoder has no Allow argument; keep this fixed, bodyless case local.
        var header = String(
            "HTTP/1.1 405 \r\nAllow: ",
            String(", ").join(result.allow),
            "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
        )
        var response = List[UInt8]()
        for byte in header.as_bytes():
            response.append(byte)
        return response^
    raise Error("unsupported route outcome")


def dispatch_wire(
    router: Router,
    request: WireRequest,
    handler: def(RouteResult, WireRequest) raises thin -> List[UInt8],
    max_response_body_bytes: Int,
) raises -> List[UInt8]:
    """Route one complete request; return a whole framed response or raise before I/O.

    Args:
        router: Router (Router).
        request: Request (WireRequest).
        handler: Handler (def(RouteResult, WireRequest) raises thin -> List[UInt8]).
        max_response_body_bytes: Max response body bytes (Int).

    Returns:
        The List[UInt8] result of `dispatch_wire`.

    Raises:
        Propagates errors from the underlying web service operations.
    """
    var outcome = _lookup(router, request)
    if not outcome or outcome.value().status != RouteStatus.matched:
        return _unmatched(outcome)
    var result = outcome.take()
    var body = handler(result, request)
    return encode_response(
        200, body, max_response_body_bytes, request.method == "HEAD"
    )


def dispatch_wire(
    router: Router,
    request: WireRequest,
    handler: def(RouteResult, WireRequest) raises thin -> WebResponse,
    max_response_body_bytes: Int,
) raises -> List[UInt8]:
    """Frame a routed text response; the encoder owns length and connection framing.

    Args:
        router: Router (Router).
        request: Request (WireRequest).
        handler: Handler (def(RouteResult, WireRequest) raises thin -> WebResponse).
        max_response_body_bytes: Max response body bytes (Int).

    Returns:
        The List[UInt8] result of `dispatch_wire`.

    Raises:
        Propagates errors from the underlying web service operations.
    """
    var outcome = _lookup(router, request)
    if not outcome or outcome.value().status != RouteStatus.matched:
        return _unmatched(outcome)
    var result = outcome.take()
    return _frame(handler(result, request), request, max_response_body_bytes)


def dispatch_wire[
    State: Movable
](
    router: Router,
    request: WireRequest,
    mut state: State,
    handler: def(
        mut State, RouteResult, WireRequest
    ) raises thin -> WebResponse,
    max_response_body_bytes: Int,
) raises -> List[UInt8]:
    """Invoke the stateful handler once, only for a matched route.

    Parameters:
        State: State (Movable).

    Args:
        router: Router (Router).
        request: Request (WireRequest).
        state: State (State).
        handler: Handler (def( mut State, RouteResult, WireRequest ) raises thin -> WebResponse).
        max_response_body_bytes: Max response body bytes (Int).

    Returns:
        The List[UInt8] result of `dispatch_wire`.

    Raises:
        Propagates errors from the underlying web service operations.
    """
    var outcome = _lookup(router, request)
    if not outcome or outcome.value().status != RouteStatus.matched:
        return _unmatched(outcome)
    var result = outcome.take()
    return _frame(
        handler(state, result, request), request, max_response_body_bytes
    )


def _frame(
    response: WebResponse, request: WireRequest, max_response_body_bytes: Int
) raises -> List[UInt8]:
    var body = response.body.as_bytes()
    if len(body) > max_response_body_bytes:
        raise Error("response body limit exceeded")
    var wire = encode_response(
        response.status, List[UInt8](body), max_response_body_bytes, True
    )
    # Remove only the final empty line, leaving encoder-owned fields intact.
    _ = wire.pop()
    _ = wire.pop()
    for name in response.headers.keys():
        append_response_field(wire, name, response.headers[name])
    for field in response._fields:
        append_response_field(wire, field[0], field[1])
    for cookie in response.cookies:
        append_response_field(wire, "Set-Cookie", cookie)
    wire.append(13)
    wire.append(10)
    if request.method != "HEAD":
        for b in body:
            wire.append(b)
    return wire^


trait ChunkSource(Movable, Deinitable):
    """Produce one nonempty bounded payload per pull, or None at EOF."""
    def ready(self, now_ms: Int) -> Bool:
        """Defer a pull without signalling EOF.

        Args:
            now_ms: Monotonic milliseconds.

        Returns:
            True if a pull can proceed; defaults to true.
        """
        return True

    def next_chunk(mut self, limit: Int) raises -> Optional[List[UInt8]]:
        """Pull without blocking.

        Args:
            limit: Maximum payload bytes.

        Returns:
            Owned nonempty bytes or None at permanent EOF.

        Raises:
            Producer failure; do not retry.
        """
        ...


struct StreamReply[S: ChunkSource](Movable):
    """Owned lazy source or ordinary response. Dispatch frames fixed replies.

    Parameters:
        S: Type of the optional lazy producer.
    """
    var _source: Optional[Self.S]
    var _fixed: Optional[WebResponse]
    var fixed_wire: Optional[List[UInt8]]
    """Complete fixed response after dispatch, absent for streams."""
    var head_only: Bool
    """Suppress pulls and terminal chunk on HEAD."""
    var content_type: String
    """Media type validated when starting the stream."""

    def __init__(out self, var response: WebResponse):
        """Select ordinary framing.

        Args:
            response: Owned text response.
        """
        self._fixed = response^
        self._source = None
        self.fixed_wire = None
        self.head_only = False
        self.content_type = String()

    def __init__(out self, var source: Self.S, var media: String):
        """Select lazy streaming.

        Args:
            source: Owned nonblocking producer.
            media: Content-Type value.
        """
        self._source = source^
        self._fixed = None
        self.fixed_wire = None
        self.head_only = False
        self.content_type = media^

    def next_chunk(mut self, limit: Int) raises -> Optional[List[UInt8]]:
        """Pull once after reserving capacity. EOF and errors retire the source.

        Args:
            limit: Positive payload byte cap.

        Returns:
            One payload or None at EOF.

        Raises:
            Invalid limit, empty or oversized chunk, or producer failure.
        """
        if not self._source:
            return None
        if limit <= 0:
            raise Error("positive chunk limit required")
        var source = self._source.take()
        var chunk = source.next_chunk(limit)
        if chunk:
            if len(chunk.value()) == 0 or len(chunk.value()) > limit:
                raise Error("invalid stream chunk size")
            self._source = source^
        return chunk^


def dispatch_stream_wire[S: ChunkSource](
    router: Router, request: WireRequest,
    handler: def(RouteResult, WireRequest) raises thin -> StreamReply[S],
    cap: Int,
) raises -> StreamReply[S]:
    """Use the same match, errors and fixed framing as dispatch_wire.

    Parameters:
        S: Producer type.

    Args:
        router: Registered routes.
        request: Decoded request.
        handler: Matched route callback.
        cap: Fixed body byte budget.

    Returns:
        An owned response for the connection.

    Raises:
        Handler or framing failure.
    """
    var outcome = _lookup(router, request)
    if not outcome or outcome.value().status != RouteStatus.matched:
        var miss = StreamReply[S](WebResponse(400, ""))
        miss._fixed = None
        miss.fixed_wire = _unmatched(outcome)
        return miss^
    var reply = handler(outcome.value(), request)
    return _prepare(reply^, request, cap)


def _prepare[S: ChunkSource](var reply: StreamReply[S], request: WireRequest, cap: Int) raises -> StreamReply[S]:
    reply.head_only = request.method == "HEAD"
    if reply._fixed:
        reply.fixed_wire = _frame(reply._fixed.take(), request, cap)
    elif reply.head_only:
        reply._source = None
    return reply^
