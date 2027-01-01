"""Single-scope, root-driven periodic workers on a caller-owned tick axis."""
from std.memory import ArcPointer
from moeqio.policy.scheduler import Schedule, TickPolicy
from moeqio.task_scope import ChildHandle, _Tasks

comptime Worker = def(Int) raises thin -> None
"""Worker for scheduled worker."""


comptime TickClock = def() thin -> UInt64
"""Tickclock for scheduled worker."""


@fieldwise_init
struct _Cooldown(Movable):
    var clock: TickClock
    var delay: UInt64
    var due: Optional[UInt64]
    var open: Bool


@fieldwise_init
struct _Job(Movable):
    var worker: Worker
    var argument: Int
    var done: ArcPointer[Bool]
    var cooldown: Optional[ArcPointer[_Cooldown]]


def _run(var job: _Job) raises:
    job.worker(job.argument)
    if job.cooldown:
        ref state = job.cooldown.value()[]
        if state.open:
            var exit_tick = state.clock()
            if state.delay <= UInt64.max - exit_tick:
                state.due = exit_tick + state.delay
    job.done[] = True


@fieldwise_init
struct _Binding(Movable):
    var key: String
    var worker: Worker
    var argument: Int
    var done: ArcPointer[Bool]
    var cooldown: Optional[ArcPointer[_Cooldown]]
    var child: Optional[ChildHandle]
    var fixed: Optional[Schedule]

    def next_due(self) -> Optional[UInt64]:
        if self.cooldown:
            return self.cooldown.value()[].due.copy()
        return self.fixed.value().next_due()


struct WorkerHost:
    """Worker host with _tasks, _capacity, _closed, _bindings."""

    var _tasks: _Tasks
    var _capacity: Int
    var _closed: Bool
    var _bindings: List[_Binding]

    def __init__(out self, tasks: _Tasks, capacity: Int) raises:
        """Initialize WorkerHost using the supplied configuration.

        Args:
            tasks: Tasks (_Tasks).
            capacity: Maximum number of slots.

        Raises:
            Reported failures include: schedule capacity must be positive.
        """
        self._tasks = tasks.copy()
        if capacity <= 0:
            raise Error("schedule capacity must be positive")
        self._capacity = capacity
        self._closed = False
        self._bindings = List[_Binding]()

    def register(
        mut self,
        var key: String,
        first_due: UInt64,
        period: UInt64,
        worker: Worker,
        argument: Int,
    ) raises:
        """Register a method and path pattern under the supplied route ID.

        Args:
            key: Lookup key transferred to the callee.
            first_due: First due (UInt64).
            period: Period (UInt64).
            worker: Callback to run on the submitted argument.
            argument: Value passed to the callback.

        Raises:
            Propagates errors from the underlying scheduled worker operations.
        """
        var schedule = Schedule(
            first_due=first_due, period=period, policy=TickPolicy.skip, limit=1
        )
        self._check_registration(key)
        self._bindings.append(
            _Binding(
                key^, worker, argument, ArcPointer(True), None, None, schedule^
            )
        )

    def register_cooldown(
        mut self,
        var key: String,
        first_due: UInt64,
        delay: UInt64,
        worker: Worker,
        argument: Int,
        clock: TickClock,
    ) raises:
        """Sample the dispatch-axis clock at successful return; overflow ends recurrence.

        Args:
            key: Lookup key transferred to the callee.
            first_due: First due (UInt64).
            delay: Delay (UInt64).
            worker: Callback to run on the submitted argument.
            argument: Value passed to the callback.
            clock: Clock (TickClock).

        Raises:
            Reported failures include: cooldown must be positive.
        """
        self._check_registration(key)
        if not delay:
            raise Error("cooldown must be positive")
        var state = ArcPointer(_Cooldown(clock, delay, first_due, True))
        self._bindings.append(
            _Binding(
                key^, worker, argument, ArcPointer(True), state^, None, None
            )
        )

    def _check_registration(self, key: String) raises:
        if self._closed:
            raise Error("worker admission closed")
        if self._index(key) >= 0:
            raise Error("duplicate schedule key")
        if len(self._bindings) == self._capacity:
            raise Error("schedule table full")

    def close_admission(mut self):
        """Prevent new starts and rearming without interrupting admitted work.
        """
        self._closed = True
        for i in range(len(self._bindings)):
            ref slot = self._bindings[i]
            if slot.cooldown:
                slot.cooldown.value()[].open = False

    def _index(self, key: String) -> Int:
        for i in range(len(self._bindings)):
            if self._bindings[i].key == key:
                return i
        return -1

    def dispatch(mut self, now: UInt64) raises:
        """Start at most once per due key. A busy or rejected tick is not retried.

        Args:
            now: Now (UInt64).

        Raises:
            Reported failures include: scheduled worker spawn rejected.
        """
        while not self._closed:
            var best = -1
            var earliest = now
            for i in range(len(self._bindings)):
                var due = self._bindings[i].next_due()
                if (
                    due
                    and due.value() <= now
                    and (best < 0 or due.value() < earliest)
                ):
                    best = i
                    earliest = due.value()
            if best < 0:
                return
            ref slot = self._bindings[best]
            var start = True
            if slot.cooldown:
                slot.cooldown.value()[].due = None
            else:
                var decision = slot.fixed.value().poll(
                    now, busy=not slot.done[]
                )
                start = decision.starts != 0
            if start:
                var job = _Job(
                    slot.worker,
                    slot.argument,
                    slot.done.copy(),
                    slot.cooldown.copy(),
                )
                var result = self._tasks.spawn_tracked(_run, job^)
                if not result.handle:
                    raise Error("scheduled worker spawn rejected")
                slot.done[] = False
                slot.child = result.handle.take()

    def join(mut self, key: String) raises:
        """Wait for the last admission without changing the schedule.

        Args:
            key: Lookup key.

        Raises:
            Reported failures include: unknown worker key.
        """
        var i = self._index(key)
        if i < 0:
            raise Error("unknown worker key")
        if self._bindings[i].child:
            self._tasks.wait_exited(self._bindings[i].child.value())
            self._bindings[i].child = None

    def cancel(mut self, key: String) raises -> Bool:
        """Stop future starts and drain admitted work; no child is interrupted.

        Args:
            key: Lookup key.

        Returns:
            The Bool result of `cancel`.

        Raises:
            Propagates errors from the underlying scheduled worker operations.
        """
        var i = self._index(key)
        if i < 0:
            return False
        if self._bindings[i].cooldown:
            self._bindings[i].cooldown.value()[].open = False
        self.join(key)
        _ = self._bindings.pop(i)
        return True
