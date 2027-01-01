"""App: App."""

from moeqio.http_wire import WireRequest
from moeqio.router import Router, RouteResult
from moeqio.web_dispatch import WebResponse
from moeqio.web_service import dispatch_wire, dispatch_stream_wire, ChunkSource, StreamReply
from moeqio.web_service import _prepare, _lookup, _unmatched
from moeqio.router import RouteStatus


struct App(Movable):
    """Own routes and a response body budget, not a listener or request parser.
    """

    var _router: Router
    var _max_response_body_bytes: Int

    def __init__(out self, *, max_response_body_bytes: Int):
        """Initialize App using the supplied configuration.

        Args:
            max_response_body_bytes: Max response body bytes (Int).
        """
        self._router = Router()
        self._max_response_body_bytes = max_response_body_bytes

    def register(
        mut self, method: String, pattern: String, route_id: Int
    ) raises:
        """Register a caller-owned ID; propagate Router conflicts without replacing routes.

        Args:
            method: HTTP request method.
            pattern: Pattern to match.
            route_id: Identifier returned on a successful route match.

        Raises:
            Propagates errors from the underlying app operations.
        """
        self._router.register(method, pattern, route_id)

    def dispatch(
        self,
        request: WireRequest,
        handler: def(RouteResult, WireRequest) raises thin -> WebResponse,
    ) raises -> List[UInt8]:
        """Return one framed response. The byte budget includes the HEAD representation.

        Args:
            request: Request (WireRequest).
            handler: Handler (def(RouteResult, WireRequest) raises thin -> WebResponse).

        Returns:
            The List[UInt8] result of `dispatch`.

        Raises:
            Propagates errors from the underlying app operations.
        """
        return dispatch_wire(
            self._router, request, handler, self._max_response_body_bytes
        )

    def dispatch[
        State: Movable
    ](
        self,
        request: WireRequest,
        mut state: State,
        handler: def(
            mut State, RouteResult, WireRequest
        ) raises thin -> WebResponse,
    ) raises -> List[UInt8]:
        """Borrow caller state on a match. Framing errors do not undo mutations.

        Parameters:
            State: State (Movable).

        Args:
            request: Request (WireRequest).
            state: State (State).
            handler: Handler (def( mut State, RouteResult, WireRequest ) raises thin -> WebResponse).

        Returns:
            The List[UInt8] result of `dispatch`.

        Raises:
            Propagates errors from the underlying app operations.
        """
        return dispatch_wire(
            self._router, request, state, handler, self._max_response_body_bytes
        )

    def dispatch_stream[S: ChunkSource](
        self, request: WireRequest,
        handler: def(RouteResult, WireRequest) raises thin -> StreamReply[S],
    ) raises -> StreamReply[S]:
        """Match once. HEAD may invoke the handler but never pulls its source.

        Parameters:
            S: Producer type.

        Args:
            request: Decoded HTTP request.
            handler: Callback for matched routes only.

        Returns:
            Fixed wire bytes or a lazy source for the writer.

        Raises:
            Handler or framing failure.
        """
        return dispatch_stream_wire(
            self._router, request, handler, self._max_response_body_bytes
        )

    def dispatch_stream[S: ChunkSource, T: Movable](self, request: WireRequest, mut state: T, handler: def(mut T, RouteResult, WireRequest) raises thin -> StreamReply[S]) raises -> StreamReply[S]:
        """Dispatch with application state borrowed for one callback.

        Parameters:
            S: Producer type.
            T: Application state type.

        Args:
            request: Decoded HTTP request.
            state: Shared event-loop state.
            handler: Matched callback; defer producer effects until first pull.

        Returns:
            Owned fixed wire bytes or a lazy source.

        Raises:
            Handler or framing failure.
        """
        var outcome = _lookup(self._router, request)
        if not outcome or outcome.value().status != RouteStatus.matched:
            var miss = StreamReply[S](WebResponse(400, ""))
            miss._fixed = None
            miss.fixed_wire = _unmatched(outcome)
            return miss^
        return _prepare(handler(state, outcome.value(), request), request, self._max_response_body_bytes)
