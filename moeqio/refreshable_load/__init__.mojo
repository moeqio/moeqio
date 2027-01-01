"""Duplicate suppression for tasks on one cooperative executor (not OS threads)."""
from std.ffi import external_call
from std.memory import ArcPointer


@fieldwise_init
struct _Flight(Movable):
    var done: Bool
    var error: Optional[String]
    var data: List[UInt8]


@fieldwise_init
struct _Registry(Movable):
    var _active: Dict[String, ArcPointer[_Flight]]
    var _live: Int
    var _leader_limit: Int
    var _waiter_limit: Int
    var _waiting: Int


struct RefreshableReportGroup(Movable):
    """Refreshable report group with _state."""

    var _state: ArcPointer[_Registry]

    def __init__(out self, max_leaders: Int, max_waiters: Int) raises:
        """Initialize RefreshableReportGroup using the supplied configuration.

        Args:
            max_leaders: Max leaders (Int).
            max_waiters: Max waiters (Int).

        Raises:
            Reported failures include: invalid report group limits.
        """
        if max_leaders < 1 or max_waiters < 0:
            raise Error("invalid report group limits")
        self._state = ArcPointer(_Registry({}, 0, max_leaders, max_waiters, 0))

    def forget(self, key: String) raises:
        """Detach the current flight, if any; existing callers keep their result.

        Args:
            key: Lookup key.

        Raises:
            Propagates errors from the underlying refreshable load operations.
        """
        if key in self._state[]._active:
            _ = self._state[]._active.pop(key)

    def waiting(self) -> Int:
        """Waiting for RefreshableReportGroup.

        Returns:
            The Int result of `waiting`.
        """
        return self._state[]._waiting

    def run[
        T: Movable, //, loader: def(T, String) raises thin -> List[UInt8]
    ](self, context: T, key: String) raises -> List[UInt8]:
        """Run for RefreshableReportGroup.

        Parameters:
            T: Element type.
            loader: Loader (def(T, String) raises thin -> List[UInt8]).

        Args:
            context: Context (T).
            key: Lookup key.

        Returns:
            The List[UInt8] result of `run`.

        Raises:
            Reported failures include: waiter limit; report wait stopped; live leader limit.
        """
        if key in self._state[]._active:
            if self._state[]._waiting >= self._state[]._waiter_limit:
                raise Error("waiter limit")
            var flight = self._state[]._active[key].copy()
            self._state[]._waiting += 1
            while not flight[].done:
                if not external_call["ms_park", Int]():
                    self._state[]._waiting -= 1
                    raise Error("report wait stopped")
            self._state[]._waiting -= 1
            if flight[].error:
                raise Error(flight[].error.value())
            return flight[].data.copy()

        if self._state[]._live >= self._state[]._leader_limit:
            raise Error("live leader limit")
        var flight = ArcPointer(_Flight(False, None, []))
        self._state[]._active[key.copy()] = flight.copy()
        self._state[]._live += 1
        try:
            flight[].data = loader(context, key)
        except err:
            flight[].error = String(err)
        # The live Arc allocation identifies this generation across loader yields.
        if key in self._state[]._active:
            if Pointer(to=self._state[]._active[key][]) == Pointer(to=flight[]):
                _ = self._state[]._active.pop(key)
        self._state[]._live -= 1
        flight[].done = True
        external_call["ms_notify", NoneType]()
        if flight[].error:
            raise Error(flight[].error.value())
        return flight[].data.copy()
