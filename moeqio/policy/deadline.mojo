"""Single-owner deadlines measured in absolute caller-supplied ticks."""


def deadline_after(start: UInt64, timeout: UInt64) -> UInt64:
    """Saturate a relative timeout at the last representable tick.

    Args:
        start: Start (UInt64).
        timeout: Timeout (UInt64).

    Returns:
        The UInt64 result of `deadline_after`.
    """
    comptime limit = UInt64(0xFFFFFFFFFFFFFFFF)
    return start + min(timeout, limit - start)


struct DeadlineContext(Movable):
    """Deadline context with _deadline, _last, _cancelled."""

    var _deadline: UInt64
    var _last: UInt64
    var _cancelled: Bool

    def __init__(out self, deadline: UInt64, start: UInt64):
        """Initialize DeadlineContext using the supplied configuration.

        Args:
            deadline: Deadline (UInt64).
            start: Start (UInt64).
        """
        self._deadline = deadline
        self._last = start
        self._cancelled = False

    def child(mut self, requested: UInt64, now: UInt64) raises -> Self:
        """Observe now and snapshot cancellation and the earlier deadline.

        Args:
            requested: Requested (UInt64).
            now: Now (UInt64).

        Returns:
            The Self result of `child`.

        Raises:
            Propagates errors from the underlying deadline operations.
        """
        self._advance(now)
        var result = Self(min(self._deadline, requested), now)
        result._cancelled = self._cancelled
        return result^

    def deadline(self) -> UInt64:
        """Deadline for DeadlineContext.

        Returns:
            The value of `self._deadline`.
        """
        return self._deadline

    def is_cancelled(self) -> Bool:
        """Is cancelled for DeadlineContext.

        Returns:
            The value of `self._cancelled`.
        """
        return self._cancelled

    def cancel(mut self):
        """Cancel for DeadlineContext."""
        self._cancelled = True

    def expired(mut self, now: UInt64) raises -> Bool:
        """Test the time boundary only; cancellation is a separate signal.

        Args:
            now: Now (UInt64).

        Returns:
            The Bool result of `expired`.

        Raises:
            Propagates errors from the underlying deadline operations.
        """
        self._advance(now)
        return now >= self._deadline

    def remaining(mut self, now: UInt64) raises -> UInt64:
        """Ticks to the deadline, independent of cancellation.

        Args:
            now: Now (UInt64).

        Returns:
            The UInt64 result of `remaining`.

        Raises:
            Propagates errors from the underlying deadline operations.
        """
        self._advance(now)
        return self._deadline - min(now, self._deadline)

    def _advance(mut self, now: UInt64) raises:
        if now < self._last:
            raise Error("monotonic tick rolled back")
        self._last = now
