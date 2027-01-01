"""Synchronous deadline-then-breaker calls driven by a single owner's ticks."""

from moeqio.policy.circuit_breaker import CircuitBreaker
from moeqio.policy.deadline import DeadlineContext


@fieldwise_init
struct GuardStatus(Equatable, ImplicitlyCopyable):
    """Guard status with _code."""

    var _code: Int
    comptime expired = Self(0)
    """Expired for GuardStatus."""
    comptime open = Self(1)
    """Open for GuardStatus."""
    comptime failed = Self(2)
    """Failed for GuardStatus."""
    comptime success = Self(3)
    """Success for GuardStatus."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self._code == other._code


@fieldwise_init
struct GuardResult(ImplicitlyCopyable):
    """Guard result with status, probe."""

    var status: GuardStatus
    """Status for GuardResult."""
    var probe: Bool
    """Probe for GuardResult."""


def guarded_call[
    T: Movable
](
    value: T,
    handler: def(T) raises thin -> None,
    now: UInt64,
    mut deadline: DeadlineContext,
    mut breaker: CircuitBreaker,
) raises -> GuardResult:
    """Run handler at most once; settle its permit only after return or throw.

    Parameters:
        T: Element type.

    Args:
        value: Value (T).
        handler: Handler (def(T) raises thin -> None).
        now: Now (UInt64).
        deadline: Deadline (DeadlineContext).
        breaker: Breaker (CircuitBreaker).

    Returns:
        The GuardResult result of `guarded_call`.

    Raises:
        Reported failures include: invalid permit.
    """
    if deadline.expired(now):
        return GuardResult(GuardStatus.expired, False)
    var admitted = breaker.try_acquire(now)
    if not admitted:
        return GuardResult(GuardStatus.open, False)
    var permit = admitted.take()
    try:
        handler(value)
    except:
        if not breaker.record_failure(permit, now):
            raise Error("invalid permit")
        return GuardResult(GuardStatus.failed, permit.probe)
    if not breaker.record_success(permit, now):
        raise Error("invalid permit")
    return GuardResult(GuardStatus.success, permit.probe)
