"""One heap slot per accepted child, shared only by worker and ticket.

Single cooperative executor; wait validates scope and root before slot access.
No slot reuse or ordinal lookup. Last owner destroys an unclaimed value.
"""
from std.memory import ArcPointer
from moeqio.task_scope import ChildHandle, _Tasks


@fieldwise_init
struct ResultTicket[R: Movable & Deinitable](Movable):
    """Result ticket with _tasks, _child, _slot.

    Parameters:
        R: R (Movable & Deinitable).
    """

    var _tasks: _Tasks
    var _child: ChildHandle
    var _slot: ArcPointer[Optional[Self.R]]

    def wait_exited(self) raises:
        """Root-only, repeatable wait in the issuing scope; may drive siblings.

        Raises:
            Propagates errors from the underlying task result operations.
        """
        self._tasks.wait_exited(self._child)

    def take(self) raises -> Self.R:
        """Transfer the value once. Failure or cancellation takes precedence.

        Returns:
            The Self.R result of `take`.

        Raises:
            Reported failures include: result already taken.
        """
        self.wait_exited()
        if not self._slot[]:
            raise Error("result already taken")
        return self._slot[].take()


@fieldwise_init
struct ResultSpawn[A: Movable & Deinitable, R: Movable & Deinitable](Movable):
    """Result spawn with handle, rejected.

    Parameters:
        A: A (Movable & Deinitable).
        R: R (Movable & Deinitable).
    """

    var handle: Optional[ResultTicket[Self.R]]
    """Handle for ResultSpawn."""
    var rejected: Optional[Self.A]
    """Rejected for ResultSpawn."""


@fieldwise_init
struct _Job[A: Movable & Deinitable, R: Movable & Deinitable](Movable):
    var worker: def(var Self.A) raises thin -> Self.R
    var argument: Optional[Self.A]
    var slot: ArcPointer[Optional[Self.R]]


def _run[
    A: Movable & Deinitable, R: Movable & Deinitable
](var job: _Job[A, R]) raises:
    var result = job.worker(job.argument.take())
    job.slot[] = Optional(result^)


def spawn_result[
    A: Movable & Deinitable, R: Movable & Deinitable
](
    tasks: _Tasks, worker: def(var A) raises thin -> R, var argument: A
) -> ResultSpawn[A, R]:
    """Start a named thin worker, or return the original argument in rejected.

    Parameters:
        A: A (Movable & Deinitable).
        R: R (Movable & Deinitable).

    Args:
        tasks: Tasks (_Tasks).
        worker: Callback to run on the submitted argument.
        argument: Value passed to the callback transferred to the callee.

    Returns:
        The ResultSpawn[A, R] result of `spawn_result`.
    """
    var slot = ArcPointer(Optional[R](None))
    var started = tasks.spawn_tracked(
        _run[A, R], _Job[A, R](worker, Optional(argument^), slot.copy())
    )
    if not started.handle:
        var refused = started.rejected.take()
        return ResultSpawn[A, R](None, Optional(refused.argument.take()))
    return ResultSpawn[A, R](
        Optional(ResultTicket[R](tasks.copy(), started.handle.take(), slot^)),
        None,
    )
