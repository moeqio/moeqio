"""Opt-in root-side group admission on the cooperative task executor.

Reference: golang.org/x/sync v0.1.0, errgroup/errgroup.go (Go, TryGo,
SetLimit). The logical width is fixed for the lexical scope: negative means
unlimited, zero admits nothing (a waiting submit cannot progress). Native
allocation and ordinal exhaustion are still possible. Worker failure and
scope cancellation follow task_scope, not Go's context semantics.
"""
from std.atomic import Atomic
from std.ffi import external_call
from std.memory import ArcPointer
from moeqio.task_scope import _Scope, _Tasks, task_scope


@fieldwise_init
struct _Slots(Copyable):
    var limit: Int
    var active: ArcPointer[Atomic[Int64]]

    def full(self) -> Bool:
        return self.limit >= 0 and Int(self.active[].load()) >= self.limit


def _await_slot(slots: _Slots) raises:
    while slots.full():
        if not external_call["ms_park", Int]():
            # wait_exited reports cancellation to the root. Do not record
            # a housekeeping wake as a worker failure during join.
            return


@fieldwise_init
struct _Job[T: Movable & Deinitable](Movable):
    var slots: _Slots
    var worker: def(var Self.T) raises thin -> None
    var argument: Optional[Self.T]


def _release(slots: _Slots):
    _ = slots.active[].fetch_sub(1)
    external_call["ms_notify", NoneType]()


def _run[T: Movable & Deinitable](var job: _Job[T]) raises:
    try:
        job.worker(job.argument.take())
    finally:
        _release(job.slots)


@fieldwise_init
struct WaitingGroup(Movable):
    """Waiting group with _tasks, _slots."""

    var _tasks: _Tasks
    var _slots: _Slots

    def try_spawn[
        T: Movable & Deinitable
    ](
        self, worker: def(var T) raises thin -> None, var argument: T
    ) -> Optional[T]:
        """Never drives the executor; return the original argument on refusal.

        Parameters:
            T: Element type.

        Args:
            worker: Callback to run on the submitted argument.
            argument: Value passed to the callback transferred to the callee.

        Returns:
            The Optional[T] result of `try_spawn`.
        """
        if self._slots.full():
            return Optional(argument^)
        var refused = self._tasks.spawn(
            _run[T], _Job[T](self._slots.copy(), worker, Optional(argument^))
        )
        if refused:
            var job = refused.take()
            return Optional(job.argument.take())
        # Enqueue does not run the child on this cooperative executor.
        _ = self._slots.active[].fetch_add(1)
        return None

    def spawn_wait[
        T: Movable & Deinitable
    ](self, worker: def(var T) raises thin -> None, var argument: T) raises:
        """Root only. When full, drive children until *any* slot is released.

        Parameters:
            T: Element type.

        Args:
            worker: Callback to run on the submitted argument.
            argument: Value passed to the callback transferred to the callee.

        Raises:
            Reported failures include: group admission waiter rejected; group spawn rejected.
        """
        if self._slots.full():
            # This internal child consumes no group slot. Waiting on it lets the
            # root drive the scheduler without choosing one specific worker.
            var waiter = self._tasks.spawn_tracked(
                _await_slot, self._slots.copy()
            )
            if not waiter.handle:
                raise Error("group admission waiter rejected")
            self._tasks.wait_exited(waiter.handle.value())
        if self.try_spawn(worker, argument^):
            raise Error("group spawn rejected")


@fieldwise_init
struct _WaitingScope(Movable):
    var scope: _Scope
    var limit: Int

    def __enter__(self) raises -> WaitingGroup:
        return WaitingGroup(
            self.scope.__enter__(),
            _Slots(self.limit, ArcPointer(Atomic[Int64](0))),
        )

    def __exit__(self) raises:
        self.scope.__exit__()

    def __exit__(self, err: Error) -> Bool:
        return self.scope.__exit__(err)


def waiting_group(limit: Int) -> _WaitingScope:
    """Waiting group for group admission.

    Args:
        limit: Upper bound for the operation.

    Returns:
        The _WaitingScope result of `waiting_group`.
    """
    return _WaitingScope(task_scope(Int.max), limit)
