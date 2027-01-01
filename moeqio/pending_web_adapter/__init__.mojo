"""Pending web adapter: Ticket, PendingWeb."""

from std.memory import ArcPointer
from moeqio.task_dispatch_adapter import Dispatcher, Running
from moeqio.router import Router, RouteResult
from moeqio.task_scope import _Tasks
from moeqio.web_dispatch import WebResponse, dispatch

comptime Handler = def(
    String, Int, Dict[String, String]
) raises thin -> WebResponse
"""Callback invoked by the adapter with request and routing data."""


comptime PollReady = def() raises thin -> Bool
"""Pollready for pending web adapter."""


struct _Reply(Movable):
    var error: Optional[String]
    var abandoned: Bool
    var value: Optional[WebResponse]

    def __init__(out self):
        self.error = None
        self.abandoned = False
        self.value = None


@fieldwise_init
struct Ticket(Movable):
    """Ticket with _reply."""

    var _reply: ArcPointer[_Reply]

    def abandon(self):
        """Abandon for Ticket."""
        # A caller deadline stops delivery, not execution.
        self._reply[].abandoned = True
        self._reply[].value = None
        self._reply[].error = None

    def take_error(self) -> Optional[String]:
        """Take error for Ticket.

        Returns:
            The Optional[String] result of `take_error`.
        """
        if not self._reply[].error:
            return None
        return self._reply[].error.take()

    def take(self) -> Optional[WebResponse]:
        """Take for Ticket.

        Returns:
            The Optional[WebResponse] result of `take`.
        """
        if not self._reply[].value:
            return None
        return self._reply[].value.take()


@fieldwise_init
struct _Request(Movable):
    var method: String
    var route: RouteResult
    var handler: Handler
    var reply: ArcPointer[_Reply]


def _serve(var request: _Request) raises:
    var response = dispatch(request.method, request.route, request.handler)
    if not request.reply[].abandoned:
        request.reply[].value = Optional(response^)


struct PendingWeb(Movable):
    """Pending web with _poll, _retired, _router, _handler, _tasks, _dispatcher.
    """

    var _poll: Optional[PollReady]
    var _retired: Optional[String]
    var _router: Router
    var _handler: Handler
    var _tasks: _Tasks
    var _dispatcher: Dispatcher
    var _running: Optional[Running]
    var _pending: Optional[_Request]

    def __init__(
        out self,
        var router: Router,
        handler: Handler,
        tasks: _Tasks,
        poll: Optional[PollReady] = None,
    ) raises:
        """Initialize PendingWeb using the supplied configuration.

        Args:
            router: Router (Router) transferred to the callee.
            handler: Handler (Handler).
            tasks: Tasks (_Tasks).
            poll: Poll (Optional[PollReady]). Defaults to None.

        Raises:
            Propagates errors from the underlying pending web adapter operations.
        """
        self._poll = poll
        self._retired = None
        self._router = router^
        self._handler = handler
        self._tasks = tasks.copy()
        self._dispatcher = Dispatcher()
        self._running = None
        self._pending = None

    def submit(mut self, var method: String, path: String) raises -> Ticket:
        """Submit for PendingWeb.

        Args:
            method: HTTP request method transferred to the callee.
            path: Path to use.

        Returns:
            The Ticket result of `submit`.

        Raises:
            Reported failures include: dispatch scope closed; pending slot full.
        """
        if self._retired:
            raise Error(self._retired.value())
        if self._tasks.signal().cancelled():
            raise Error("dispatch scope closed")
        if self._pending:
            raise Error("pending slot full")
        var route = self._router.route(method, path)
        var ticket = Ticket(ArcPointer(_Reply()))
        var request = _Request(
            method^, route^, self._handler, ticket._reply.copy()
        )
        if self._running or self._poll:
            self._pending = Optional(request^)
        else:
            self._running = Optional(
                self._dispatcher.dispatch(self._tasks, _serve, request^)
            )
        return ticket^

    def cancel_pending(mut self, ticket: Ticket) -> Bool:
        """Cancel pending for PendingWeb.

        Args:
            ticket: Ticket (Ticket).

        Returns:
            The Bool result of `cancel_pending`.
        """
        if not self._pending:
            return False
        if Pointer(to=self._pending.value().reply[]) != Pointer(
            to=ticket._reply[]
        ):
            return False
        self._pending = None
        ticket.abandon()
        return True

    def replace_retired(mut self, handler: Handler, poll: PollReady) raises:
        """Replace retired for PendingWeb.

        Args:
            handler: Handler (Handler).
            poll: Poll (PollReady).

        Raises:
            Reported failures include: service is not retired.
        """
        if not self._retired:
            raise Error("service is not retired")
        self._handler = handler
        self._poll = Optional(poll)
        self._retired = None

    def advance_on_notification(
        mut self, wait: def() raises thin -> None
    ) raises -> Bool:
        """Like advance, but wait and re-poll while the queued service is unready.

        The caller supplies a wait on an independent, latched event source
        armed before the initial poll. A notification never grants admission.
        The root is occupied while waiting; wait errors leave the ticket queued.

        Args:
            wait: Wait (def() raises thin -> None).

        Returns:
            The Bool result of `advance_on_notification`.

        Raises:
            Propagates errors from the underlying pending web adapter operations.
        """
        return self._advance(Optional(wait))

    def advance(mut self) raises -> Bool:
        """Advance for PendingWeb.

        Returns:
            The Bool result of `advance`.

        Raises:
            Propagates errors from the underlying pending web adapter operations.
        """
        return self._advance(None)

    def _advance(
        mut self, wait: Optional[def() raises thin -> None]
    ) raises -> Bool:
        # The scope root drives completion. No worker is spawned for a parked request.
        var finished = Bool(self._running)
        if finished:
            try:
                _ = self._running.value().finish(self._tasks)
            except e:
                if self._tasks.signal().cancelled():
                    _ = self._fail_closed_pending()
                raise e^
            self._running = None
        if self._pending:
            if self._tasks.signal().cancelled():
                return self._fail_closed_pending()
            if self._poll:
                while True:
                    try:
                        if self._poll.value()():
                            break
                    except e:
                        self._retired = Optional(String(e))
                        var request = self._pending.take()
                        if not request.reply[].abandoned:
                            request.reply[].error = self._retired.copy()
                        return True
                    if not wait:
                        return finished
                    wait.value()()
                    if self._tasks.signal().cancelled():
                        return self._fail_closed_pending()
            self._running = Optional(
                self._dispatcher.dispatch(
                    self._tasks, _serve, self._pending.take()
                )
            )
            return True
        return finished

    def _fail_closed_pending(mut self) -> Bool:
        # Only settle work that never acquired an execution owner.
        if not self._pending:
            return False
        var request = self._pending.take()
        if not request.reply[].abandoned:
            request.reply[].error = Optional(String("dispatch scope closed"))
        return True
