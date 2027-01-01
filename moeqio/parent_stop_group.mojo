"""Positive-width task group: parent stop is worker input, not an admission seal.

Only parent cancellation is independent. Backend cancellation, child failure,
root-only admission and lexical join retain task_scope semantics.
"""
from moeqio.parent_stop import DerivedStop
from moeqio.task_scope import _Scope, _Tasks, task_scope


@fieldwise_init
struct _Job[T: Movable & Deinitable](Movable):
    var worker: def(DerivedStop, var Self.T) raises thin -> None
    var stop: DerivedStop
    var argument: Optional[Self.T]


def _run[T: Movable & Deinitable](var job: _Job[T]) raises:
    job.worker(job.stop, job.argument.take())


@fieldwise_init
struct ParentStopGroup(Movable):
    """Parent stop group with _tasks, _stop."""

    var _tasks: _Tasks
    var _stop: DerivedStop

    def try_spawn[
        T: Movable & Deinitable
    ](
        self,
        worker: def(DerivedStop, var T) raises thin -> None,
        var argument: T,
    ) -> Optional[T]:
        """Enqueue without driving children; on refusal return the owned input.

        Parameters:
            T: Element type.

        Args:
            worker: Callback to run on the submitted argument.
            argument: Value passed to the callback transferred to the callee.

        Returns:
            The Optional[T] result of `try_spawn`.
        """
        var refused = self._tasks.spawn(
            _run[T], _Job[T](worker, self._stop.copy(), Optional(argument^))
        )
        if refused:
            var job = refused.take()
            return Optional(job.argument.take())
        return None


@fieldwise_init
struct _GroupScope(Movable):
    var scope: _Scope
    var stop: DerivedStop

    def __enter__(self) raises -> ParentStopGroup:
        return ParentStopGroup(self.scope.__enter__(), self.stop.copy())

    def __exit__(self) raises:
        self.scope.__exit__()

    def __exit__(self, err: Error) -> Bool:
        return self.scope.__exit__(err)


def parent_stop_group(stop: DerivedStop, limit: Int) -> _GroupScope:
    """Parent stop group for parent stop group.

    Args:
        stop: Stop (DerivedStop).
        limit: Upper bound for the operation.

    Returns:
        The _GroupScope result of `parent_stop_group`.
    """
    return _GroupScope(task_scope(limit), stop.copy())
