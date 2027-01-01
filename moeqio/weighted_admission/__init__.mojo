"""Whole-budget leases for one cooperative executor."""
from std.ffi import external_call
from std.memory import ArcPointer


@fieldwise_init
struct _State(Movable):
    var capacity: Int
    var free: Int
    var line: List[Int]


struct Cancellation(Movable):
    """Cancellation with _requested."""

    var _requested: ArcPointer[Bool]

    def __init__(out self):
        """Initialize Cancellation using the supplied configuration."""
        self._requested = ArcPointer(False)

    def cancel(self):
        """Cancel for Cancellation."""
        self._requested[] = True
        external_call["ms_notify", NoneType]()


@fieldwise_init
struct Lease(Movable):
    """Lease with _state, _units."""

    var _state: ArcPointer[_State]
    var _units: Int

    def units(self) -> Int:
        """Units for Lease.

        Returns:
            The value of `self._units`.
        """
        return self._units

    def __deinit__(deinit self):
        """Deinit for Lease."""
        self._state[].free += self._units
        external_call["ms_notify", NoneType]()


struct Admission(Movable):
    """Admission with _state."""

    var _state: ArcPointer[_State]

    def __init__(out self, capacity: Int) raises:
        """Initialize Admission using the supplied configuration.

        Args:
            capacity: Maximum number of slots.

        Raises:
            Reported failures include: capacity must be positive.
        """
        if capacity < 1:
            raise Error("capacity must be positive")
        self._state = ArcPointer(_State(capacity, capacity, List[Int]()))

    def acquire(self, units: Int, stop: Cancellation) raises -> Optional[Lease]:
        """Acquire for Admission.

        Args:
            units: Units (Int).
            stop: Stop (Cancellation).

        Returns:
            The Optional[Lease] result of `acquire`.

        Raises:
            Reported failures include: weight outside pool capacity.
        """
        if units < 1 or units > self._state[].capacity:
            raise Error("weight outside pool capacity")
        # The parked call's stack stays live; its key identifies this call,
        # independent of the cancellation cell or requesting worker.
        var marker: UInt8 = 0
        var key = Int(Pointer(to=marker))
        self._state[].line.append(key)
        while (
            not stop._requested[] and not external_call["ms_cancelled", Int]()
        ):
            if self._state[].line[0] == key and self._state[].free >= units:
                _ = self._state[].line.pop(0)
                self._state[].free -= units
                if len(self._state[].line):
                    external_call["ms_notify", NoneType]()
                return Lease(self._state.copy(), units)
            if not external_call["ms_park", Int]():
                break
        for i in range(len(self._state[].line)):
            if self._state[].line[i] == key:
                _ = self._state[].line.pop(i)
                break
        external_call["ms_notify", NoneType]()
        return None
