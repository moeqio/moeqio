"""Cooperative one-shot wait for an absolute Linux CLOCK_MONOTONIC deadline."""
from std.ffi import c_int, external_call


@fieldwise_init
struct TimerResult(Equatable, ImplicitlyCopyable):
    """Timer result with _code."""

    var _code: UInt8
    comptime elapsed = Self(0)
    """Elapsed for TimerResult."""
    comptime cancelled = Self(1)
    """Cancelled for TimerResult."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self._code == other._code


def wait_until(deadline_ns: Int) raises -> TimerResult:
    """Park the calling child until expiry or cancellation of its scope.

    Pass the same absolute CLOCK_MONOTONIC instant to reuse a budget.
    An already-cancelled scope wins even for a past deadline. A negative
    deadline or system failure raises rather than reporting an expiry.

    Args:
        deadline_ns: Absolute monotonic deadline in nanoseconds.

    Returns:
        The TimerResult result of `wait_until`.

    Raises:
        Reported failures include: timer requires a finite monotonic deadline; timer descriptor allocation failed; timer wait failed.
    """
    if deadline_ns < 0:
        raise Error("timer requires a finite monotonic deadline")
    # A child admitted before cancellation can first run during join.
    if external_call["ms_cancelled", Int]():
        return TimerResult.cancelled
    # The private zero-valued counter is never signalled. Only the task
    # backend owns timekeeping, cancellation ordering and wakeup.
    var fd = external_call["eventfd", c_int](
        UInt32(0), c_int(0x80000)
    )  # EFD_CLOEXEC
    if fd < 0:
        raise Error("timer descriptor allocation failed")
    try:
        var status = external_call["ms_wait_fd_until", Int](
            Int(fd), 0, deadline_ns
        )
        if status == -2:
            return TimerResult.elapsed
        if status == 0:
            return TimerResult.cancelled
        raise Error("timer wait failed")
    finally:
        _ = external_call["close", c_int](fd)
