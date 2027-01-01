"""Bounded synchronous retries of a local SQLite outbox batch on Linux."""
from std.ffi import c_int, external_call
from moeqio.messaging.local_outbox import (
    RelayResult,
    RelayStatus,
    try_relay_once,
)
from moeqio.policy.retry import RetrySchedule, RetryStatus

comptime _NS = 1_000_000_000


@fieldwise_init
struct _Timespec(Movable):
    var sec: Int
    var nsec: Int


def _now_ns() raises -> Int:
    var ts = _Timespec(0, 0)
    if external_call["clock_gettime", c_int](c_int(1), Pointer(to=ts)) != 0:
        raise Error("CLOCK_MONOTONIC failed")
    return ts.sec * _NS + ts.nsec


def _wait_until(target: Int) raises:
    var ts = _Timespec(target // _NS, target % _NS)
    while True:
        var rc = external_call["clock_nanosleep", c_int](
            c_int(1), c_int(1), Pointer(to=ts), Int(0)
        )
        if rc == 0:
            return
        if rc != 4:
            raise Error("monotonic sleep failed")


@fieldwise_init
struct PumpStop(Equatable, ImplicitlyCopyable):
    """Pump stop with _code."""

    var _code: Int
    comptime complete = Self(0)
    """Complete for PumpStop."""
    comptime attempt_limit = Self(1)
    """Attempt limit for PumpStop."""
    comptime elapsed_limit = Self(2)
    """Elapsed limit for PumpStop."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self._code == other._code


@fieldwise_init
struct PumpResult(ImplicitlyCopyable):
    """Pump result with stop, attempts, last, sink_committed."""

    var stop: PumpStop
    """Stop for PumpResult."""
    var attempts: Int
    """Attempts for PumpResult."""
    var last: RelayResult
    """Last for PumpResult."""
    var sink_committed: Bool  # Any nonempty batch committed during this call.
    """Any nonempty batch committed during this call."""


def pump(
    source: String, sink: String, *, max_attempts: Int, budget_ns: Int
) raises -> PumpResult:
    """Attempt once even at zero budget. Budget bounds retry starts, not SQLite I/O.

    Args:
        source: Source (String).
        sink: Sink (String).
        max_attempts: Max attempts (Int).
        budget_ns: Budget ns (Int).

    Returns:
        The PumpResult result of `pump`.

    Raises:
        Reported failures include: unexpected local relay status.
    """
    var policy = RetrySchedule(
        initial_delay=100_000_000,
        max_delay=400_000_000,
        max_attempts=max_attempts,
        budget=budget_ns,
    )
    var start = _now_ns()
    var attempts = 0
    var committed = False
    while True:
        attempts += 1
        var last = try_relay_once(source, sink)
        if last.status == RelayStatus.complete:
            return PumpResult(
                PumpStop.complete,
                attempts,
                last,
                committed or last.selected > 0,
            )
        if last.status == RelayStatus.acknowledgement_busy:
            committed = True
        elif last.status != RelayStatus.sink_busy:
            raise Error("unexpected local relay status")
        var elapsed = _now_ns() - start
        var decision = policy.after_failure(attempts=attempts, elapsed=elapsed)
        if decision.status == RetryStatus.attempt_limit:
            return PumpResult(PumpStop.attempt_limit, attempts, last, committed)
        if decision.status == RetryStatus.elapsed_limit:
            return PumpResult(PumpStop.elapsed_limit, attempts, last, committed)
        _wait_until(start + elapsed + decision.delay)
        if _now_ns() - start > budget_ns:
            return PumpResult(PumpStop.elapsed_limit, attempts, last, committed)
