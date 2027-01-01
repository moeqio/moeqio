"""One fixed-rate schedule on a caller-owned monotonic tick axis."""


@fieldwise_init
struct TickPolicy(Equatable, ImplicitlyCopyable):
    """Tick policy with _code."""

    var _code: Int
    comptime skip = Self(0)
    """Skip for TickPolicy."""
    comptime queue = Self(1)
    """Queue for TickPolicy."""
    comptime overlap = Self(2)
    """Overlap for TickPolicy."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self._code == other._code


@fieldwise_init
struct TickDecision(ImplicitlyCopyable):
    """Tick decision with starts, queued, dropped."""

    var starts: UInt64  # Authorized now, not executed here.
    """Authorized now, not executed here."""
    var queued: UInt64  # Still waiting after this decision.
    """Still waiting after this decision."""
    var dropped: UInt64  # This poll only, saturating.
    """This poll only, saturating."""


struct Schedule:
    """Schedule with _next, _active, _period, _policy, _limit, _queued."""

    var _next: UInt64
    var _active: Bool
    var _period: UInt64
    var _policy: TickPolicy
    var _limit: UInt64
    var _queued: UInt64
    var _last: UInt64

    def __init__(
        out self,
        *,
        first_due: UInt64,
        period: UInt64,
        policy: TickPolicy,
        limit: UInt64,
    ) raises:
        """Initialize Schedule using the supplied configuration.

        Args:
            first_due: First due (UInt64).
            period: Period (UInt64).
            policy: Policy (TickPolicy).
            limit: Upper bound for the operation.

        Raises:
            Reported failures include: catch-up limit must be positive; unknown tick policy.
        """
        if limit == 0:
            raise Error("catch-up limit must be positive")
        if (
            policy != TickPolicy.skip
            and policy != TickPolicy.queue
            and policy != TickPolicy.overlap
        ):
            raise Error("unknown tick policy")
        self._next = first_due
        self._period = period
        self._policy = policy
        self._limit = limit
        self._active = True
        self._last = 0
        self._queued = 0

    def next_due(self) -> Optional[UInt64]:
        """Next unobserved deadline, independent of any pending work.

        Returns:
            The Optional[UInt64] result of `next_due`.
        """
        if self._active:
            return self._next
        return None

    def _advance(mut self, now: UInt64) -> UInt128:
        if not self._active or now < self._next:
            return 0
        if self._period == 0:
            self._active = False
            return 1

        # Jump by division, not iteration. Widen before counting the
        # inclusive [0, UInt64.max] range, which can hold 2**64 ticks.
        var elapsed = now - self._next
        var due = UInt128(elapsed // self._period) + 1
        var last_due = now - elapsed % self._period
        comptime MAX = UInt64.max
        if now == MAX:
            self._active = False
            if last_due < MAX:
                due += 1  # The final nonrepresentable deadline clamps to MAX.
        else:
            self._next = last_due + min(self._period, MAX - last_due)
        return due

    def poll(mut self, now: UInt64, *, busy: Bool) raises -> TickDecision:
        """Poll for Schedule.

        Args:
            now: Now (UInt64).
            busy: Busy (Bool).

        Returns:
            The TickDecision result of `poll`.

        Raises:
            Reported failures include: schedule clock moved backwards.
        """
        if now < self._last:
            raise Error("schedule clock moved backwards")
        self._last = now
        var due = self._advance(now)
        var starts: UInt128 = 0
        if self._policy == TickPolicy.overlap:
            starts = min(due, UInt128(self._limit))
        elif self._policy == TickPolicy.skip:
            if not busy and due > 0:
                starts = 1
        else:
            due += UInt128(self._queued)
            if not busy and due > 0:
                starts = 1
            self._queued = UInt64(min(due - starts, UInt128(self._limit)))
        var dropped = due - starts - UInt128(self._queued)
        return TickDecision(
            UInt64(starts),
            self._queued,
            UInt64(min(dropped, UInt128(UInt64.max))),
        )
