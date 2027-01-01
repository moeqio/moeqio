"""Single-owner circuit breaker driven only by caller-supplied ticks."""

from std.memory import ArcPointer


@fieldwise_init
struct CircuitState(Equatable, ImplicitlyCopyable):
    """Circuit state with _code."""

    var _code: Int
    comptime closed = Self(0)
    """Closed for CircuitState."""
    comptime open = Self(1)
    """Open for CircuitState."""
    comptime half_open = Self(2)
    """Half open for CircuitState."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self._code == other._code


@fieldwise_init
struct CircuitPermit(Movable):
    """Circuit permit with _epoch, _spent, probe."""

    var _epoch: ArcPointer[UInt8]
    var _spent: Bool
    var probe: Bool
    """Probe for CircuitPermit."""


struct CircuitBreaker(Movable):
    """Circuit breaker with _threshold, _duration, _last, _deadline, _failures, _state.
    """

    var _threshold: UInt64
    var _duration: UInt64
    var _last: UInt64
    var _deadline: UInt64
    var _failures: UInt64
    var _state: CircuitState
    var _epoch: ArcPointer[UInt8]

    def __init__(
        out self,
        *,
        failure_threshold: UInt64,
        open_duration: UInt64,
        start: UInt64 = 0,
    ) raises:
        """Initialize CircuitBreaker using the supplied configuration.

        Args:
            failure_threshold: Failure threshold (UInt64).
            open_duration: Open duration (UInt64).
            start: Start (UInt64). Defaults to 0.

        Raises:
            Reported failures include: failure_threshold and open_duration must be positive.
        """
        if failure_threshold == 0 or open_duration == 0:
            raise Error("failure_threshold and open_duration must be positive")
        self._threshold = failure_threshold
        self._duration = open_duration
        self._last = start
        self._deadline = 0
        self._failures = 0
        self._state = CircuitState.closed
        self._epoch = ArcPointer(UInt8(0))

    def state(self) -> CircuitState:
        """State for CircuitBreaker.

        Returns:
            The value of `self._state`.
        """
        return self._state

    def try_acquire(mut self, now: UInt64) -> Optional[CircuitPermit]:
        """Try acquire for CircuitBreaker.

        Args:
            now: Now (UInt64).

        Returns:
            The Optional[CircuitPermit] result of `try_acquire`.
        """
        if now < self._last:
            return None
        self._last = now
        if self._state == CircuitState.half_open:
            return None
        if self._state == CircuitState.open:
            if now < self._deadline:
                return None
            self._state = CircuitState.half_open
        return CircuitPermit(
            self._epoch.copy(), False, self._state == CircuitState.half_open
        )

    def _accept(mut self, mut permit: CircuitPermit, now: UInt64) -> Bool:
        if (
            now < self._last
            or permit._spent
            or Pointer(to=permit._epoch[]) != Pointer(to=self._epoch[])
        ):
            return False
        permit._spent = True
        self._last = now
        return True

    def record_success(
        mut self, mut permit: CircuitPermit, now: UInt64
    ) -> Bool:
        """Record success for CircuitBreaker.

        Args:
            permit: Permit (CircuitPermit).
            now: Now (UInt64).

        Returns:
            The Bool result of `record_success`.
        """
        if not self._accept(permit, now):
            return False
        self._failures = 0
        self._state = CircuitState.closed
        return True

    def record_failure(
        mut self, mut permit: CircuitPermit, now: UInt64
    ) -> Bool:
        """Record failure for CircuitBreaker.

        Args:
            permit: Permit (CircuitPermit).
            now: Now (UInt64).

        Returns:
            The Bool result of `record_failure`.
        """
        if not self._accept(permit, now):
            return False
        self._failures += 1
        if (
            self._state == CircuitState.half_open
            or self._failures == self._threshold
        ):
            self._failures = 0
            self._state = CircuitState.open
            self._deadline = now + min(self._duration, UInt64.max - now)
            # Outstanding permits pin the old epoch, so no stale match on reuse.
            self._epoch = ArcPointer(UInt8(0))
        return True
