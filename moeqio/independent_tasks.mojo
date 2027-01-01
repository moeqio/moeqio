"""Lexical join for independent raising workers on the cooperative executor.

Worker exceptions are collected, not cancellation requests. Body errors still
cancel and join; explicit backend failures retain their normal semantics.
"""
from std.memory import ArcPointer
from moeqio.task_scope import _Scope, _Tasks, task_scope


@fieldwise_init
struct _Job[T: Movable & Deinitable](Movable):
    var worker: def(var Self.T) raises thin -> None
    var argument: Optional[Self.T]
    var first: ArcPointer[Optional[String]]


def _run[T: Movable & Deinitable](var job: _Job[T]) raises:
    try:
        job.worker(job.argument.take())
    except e:
        if not job.first[]:
            job.first[] = Optional(String(e))


@fieldwise_init
struct _Group(Movable):
    var tasks: _Tasks
    var first: ArcPointer[Optional[String]]

    def spawn[
        T: Movable & Deinitable
    ](self, worker: def(var T) raises thin -> None, var argument: T) raises:
        if self.tasks.spawn(
            _run[T], _Job[T](worker, Optional(argument^), self.first.copy())
        ):
            raise Error("independent task spawn rejected")


@fieldwise_init
struct _IndependentScope(Movable):
    var scope: _Scope
    var first: ArcPointer[Optional[String]]

    def __enter__(self) raises -> _Group:
        return _Group(self.scope.__enter__(), self.first.copy())

    def __exit__(self) raises:
        self.scope.__exit__()
        if self.first[]:
            raise Error(self.first[].take())

    def __exit__(self, err: Error) -> Bool:
        return self.scope.__exit__(err)


def independent_tasks() -> _IndependentScope:
    """No configured width: backend ordinals and system resources still bound admission.

    Returns:
        The _IndependentScope result of `independent_tasks`.
    """
    return _IndependentScope(
        task_scope(Int.max), ArcPointer(Optional[String](None))
    )
