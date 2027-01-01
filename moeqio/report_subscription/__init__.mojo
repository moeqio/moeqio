"""Keyed binary work owned by one cooperative Linux service scope.

Subscribe at the service root before handing the move-only ticket to a request.
Only a request child can wait for an unfinished report. The two limits bound
live loaders and outstanding (not yet taken or discarded) tickets per group.
Like x/sync v0.10.0 DoChan, abandonment neither forgets nor cancels the load.
"""
from std.ffi import c_int, external_call
from std.memory import ArcPointer
from moeqio.task_scope import _Tasks


@fieldwise_init
struct _Flight(Movable):
    var done: Bool
    var error: Optional[String]
    var data: List[UInt8]
    var reader: c_int
    var writer: c_int

    def completion_fd(mut self) raises -> Int:
        # Allocate once, only for timed readers of an unfinished flight.
        if self.reader < 0:
            var ends = List[c_int](length=2, fill=-1)
            if (
                external_call["pipe2", c_int](ends.unsafe_ptr(), c_int(0x80000))
                != 0
            ):  # O_CLOEXEC
                raise Error("report wait pipe failed")
            self.reader = ends[0]
            self.writer = ends[1]
        return Int(self.reader)

    def finish(mut self):
        self.done = True
        if self.writer >= 0:
            # Persistent POLLHUP broadcasts completion to every timed reader.
            _ = external_call["close", c_int](self.writer)
            self.writer = -1

    def __deinit__(deinit self):
        if self.writer >= 0:
            _ = external_call["close", c_int](self.writer)
        if self.reader >= 0:
            _ = external_call["close", c_int](self.reader)


@fieldwise_init
struct _Registry(Movable):
    var active: Dict[String, ArcPointer[_Flight]]
    var outstanding: Int


@fieldwise_init
struct ReportTicket(Movable):
    """Report ticket with _registry, _flight."""

    var _registry: ArcPointer[_Registry]
    var _flight: Optional[ArcPointer[_Flight]]

    def __deinit__(deinit self):
        """Deinit for ReportTicket."""
        if self._flight:
            self._registry[].outstanding -= 1

    def take(mut self) raises -> List[UInt8]:
        """Take for ReportTicket.

        Returns:
            The List[UInt8] result of `take`.

        Raises:
            Reported failures include: report ticket consumed; report wait stopped.
        """
        if not self._flight:
            raise Error("report ticket consumed")
        while not self._flight.value()[].done:
            if not external_call["ms_park", Int]():
                raise Error("report wait stopped")
        return self._consume()

    def take_until(mut self, deadline_ns: Int) raises -> Optional[List[UInt8]]:
        """Wait until an absolute CLOCK_MONOTONIC nanosecond cutoff.

        None means still pending: the same ticket retains its capacity slot.
        A completed load delivers bytes or raises its error exactly once.

        Args:
            deadline_ns: Absolute monotonic deadline in nanoseconds.

        Returns:
            The Optional[List[UInt8]] result of `take_until`.

        Raises:
            Reported failures include: invalid report deadline; report ticket consumed; report wait stopped.
        """
        if deadline_ns < 0:
            raise Error("invalid report deadline")
        if not self._flight:
            raise Error("report ticket consumed")
        while not self._flight.value()[].done:
            var fd = self._flight.value()[].completion_fd()
            var status = external_call["ms_wait_fd_until", Int](
                fd, 0, deadline_ns
            )
            if status == -2:
                if not self._flight.value()[].done:
                    return None
            elif status != 1:
                raise Error("report wait stopped")
        return self._consume()

    def _consume(mut self) raises -> List[UInt8]:
        var flight = self._flight.take()
        self._registry[].outstanding -= 1
        if flight[].error:
            raise Error(flight[].error.value())
        return flight[].data.copy()


@fieldwise_init
struct _Job[T: Movable & Deinitable](Movable):
    var registry: ArcPointer[_Registry]
    var flight: ArcPointer[_Flight]
    var key: String
    var context: Self.T


def _run[
    T: Movable & Deinitable, loader: def(T, String) raises thin -> List[UInt8]
](var job: _Job[T]) raises:
    try:
        job.flight[].data = loader(job.context, job.key)
    except err:
        job.flight[].error = String(err)
    job.flight[].finish()
    _ = job.registry[].active.pop(job.key)
    external_call["ms_notify", NoneType]()


struct ReportGroup(Movable):
    """Report group with _owner, _registry, _leaders, _tickets."""

    var _owner: _Tasks
    var _registry: ArcPointer[_Registry]
    var _leaders: Int
    var _tickets: Int

    def __init__(
        out self, owner: _Tasks, max_leaders: Int, max_tickets: Int
    ) raises:
        """Initialize ReportGroup using the supplied configuration.

        Args:
            owner: Owner (_Tasks).
            max_leaders: Max leaders (Int).
            max_tickets: Max tickets (Int).

        Raises:
            Reported failures include: invalid report limits.
        """
        if max_leaders < 1 or max_tickets < 1:
            raise Error("invalid report limits")
        self._owner = owner.copy()
        self._registry = ArcPointer(_Registry({}, 0))
        self._leaders = max_leaders
        self._tickets = max_tickets

    def subscribe[
        T: Copyable & Deinitable,
        //,
        loader: def(T, String) raises thin -> List[UInt8],
    ](self, context: T, key: String) raises -> ReportTicket:
        """Subscribe for ReportGroup.

        Parameters:
            T: Element type.
            loader: Loader (def(T, String) raises thin -> List[UInt8]).

        Args:
            context: Context (T).
            key: Lookup key.

        Returns:
            The ReportTicket result of `subscribe`.

        Raises:
            Reported failures include: report service stopped; report ticket limit; live leader limit; report loader rejected.
        """
        if not self._owner._active() or external_call["ms_cancelled", Int]():
            raise Error("report service stopped")
        if self._registry[].outstanding >= self._tickets:
            raise Error("report ticket limit")
        if key not in self._registry[].active:
            if len(self._registry[].active) >= self._leaders:
                raise Error("live leader limit")
            var flight = ArcPointer(_Flight(False, None, [], -1, -1))
            var job = _Job[T](
                self._registry.copy(), flight.copy(), key.copy(), context.copy()
            )
            if self._owner.spawn(_run[T, loader], job^):
                raise Error("report loader rejected")
            # Spawn only queues on this executor; no yield before publication.
            self._registry[].active[key.copy()] = flight^
        self._registry[].outstanding += 1
        return ReportTicket(
            self._registry.copy(), Optional(self._registry[].active[key].copy())
        )
