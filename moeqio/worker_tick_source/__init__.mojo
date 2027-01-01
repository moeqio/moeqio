"""A root-owned, one-slot clock source for Linux cooperative workers."""
from std.ffi import c_int, external_call
from moeqio.policy.scheduler import Schedule, TickPolicy
from moeqio.task_scope import _Tasks
from moeqio.task_timer import TimerResult, wait_until


@fieldwise_init
struct _Timespec(Movable):
    var sec: Int
    var nsec: Int


def monotonic_ns() raises -> Int:
    """Monotonic ns for worker tick source.

    Returns:
        The Int result of `monotonic_ns`.

    Raises:
        Reported failures include: monotonic clock failed.
    """
    var ts = _Timespec(0, 0)
    if external_call["clock_gettime", c_int](c_int(1), Pointer(to=ts)) != 0:
        raise Error("monotonic clock failed")
    return ts.sec * 1_000_000_000 + ts.nsec


def _timer(deadline: Int) raises:
    if wait_until(deadline) != TimerResult.elapsed:
        raise Error("tick wait cancelled")


struct WorkerTickSource:
    """Worker tick source with _clock, _pending, _stopped."""

    var _clock: Schedule
    var _pending: Optional[UInt64]
    var _stopped: Bool

    def __init__(out self, origin_ns: Int, interval_ns: Int) raises:
        """Initialize WorkerTickSource using the supplied configuration.

        Args:
            origin_ns: Origin ns (Int).
            interval_ns: Interval ns (Int).

        Raises:
            Propagates errors from the underlying worker tick source operations.
        """
        self._clock = Self._schedule(origin_ns, interval_ns)
        self._pending = None
        self._stopped = False

    @staticmethod
    def _schedule(origin_ns: Int, interval_ns: Int) raises -> Schedule:
        if (
            origin_ns < 0
            or interval_ns <= 0
            or interval_ns > Int.max - origin_ns
        ):
            raise Error("invalid tick interval or origin")
        return Schedule(
            first_due=UInt64(origin_ns + interval_ns),
            period=UInt64(interval_ns),
            policy=TickPolicy.skip,
            limit=1,
        )

    def reset(mut self, origin_ns: Int, interval_ns: Int) raises:
        """Resume production with the first new tick one interval after origin.

        Args:
            origin_ns: Origin ns (Int).
            interval_ns: Interval ns (Int).

        Raises:
            Propagates errors from the underlying worker tick source operations.
        """
        self._clock = Self._schedule(origin_ns, interval_ns)
        self._stopped = False

    def observe(mut self, now_ns: UInt64) raises:
        """Sample the clock without consuming. A full slot retains its wake.

        Args:
            now_ns: Current monotonic time in nanoseconds.

        Raises:
            Propagates errors from the underlying worker tick source operations.
        """
        if not self._stopped:
            var decision = self._clock.poll(now_ns, busy=Bool(self._pending))
            if decision.starts:
                self._pending = now_ns

    def wait(mut self, tasks: _Tasks) raises:
        """Root only. Drive sibling tasks while a timer child waits for a wake.

        Args:
            tasks: Tasks (_Tasks).

        Raises:
            Reported failures include: tick deadline exhausted; tick wait unavailable.
        """
        if self._stopped or self._pending:
            return
        var due = self._clock.next_due()
        if not due or due.value() > UInt64(Int.max):
            raise Error("tick deadline exhausted")
        var child = tasks.spawn_tracked(_timer, Int(due.value()))
        if not child.handle:
            raise Error("tick wait unavailable")
        tasks.wait_exited(child.handle.value())
        self.observe(UInt64(monotonic_ns()))

    def stop(mut self):
        """Freeze production. Service admission, not stop, gates dispatch."""
        self._stopped = True

    def take(mut self) -> Optional[UInt64]:
        """Take for WorkerTickSource.

        Returns:
            The Optional[UInt64] result of `take`.
        """
        if self._pending:
            return self._pending.take()
        return None
