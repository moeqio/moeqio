"""Task dispatch adapter: Running, Dispatcher."""

from moeqio.policy.readiness_permit import Admission, Execution
from moeqio.task_scope import ChildHandle, _Tasks


@fieldwise_init
struct Running(Movable):
    """Execution-owner receipt; dropping it is not proof of exit."""

    var _child: ChildHandle
    var _execution: Optional[Execution]

    def finish(mut self, tasks: _Tasks) raises -> Bool:
        """Finish for Running.

        Args:
            tasks: Tasks (_Tasks).

        Returns:
            The Bool result of `finish`.

        Raises:
            Propagates errors from the underlying task dispatch adapter operations.
        """
        if not self._execution:
            return False
        tasks.wait_exited(self._child)
        self._execution.take().confirm_exit()
        return True


struct Dispatcher(Movable):
    """Dispatcher with _capacity."""

    var _capacity: Admission

    def __init__(out self) raises:
        """Initialize Dispatcher using the supplied configuration.

        Raises:
            Propagates errors from the underlying task dispatch adapter operations.
        """
        self._capacity = Admission(1)

    def dispatch[
        T: Movable & Deinitable
    ](
        self,
        tasks: _Tasks,
        worker: def(var T) raises thin -> None,
        var argument: T,
    ) raises -> Running:
        """Dispatch for Dispatcher.

        Parameters:
            T: Element type.

        Args:
            tasks: Tasks (_Tasks).
            worker: Callback to run on the submitted argument.
            argument: Value passed to the callback transferred to the callee.

        Returns:
            The Running result of `dispatch`.

        Raises:
            Reported failures include: dispatcher full; spawn rejected.
        """
        var reservation = self._capacity.try_reserve(0)
        if not reservation:
            raise Error("dispatcher full")
        var child = tasks.spawn_tracked(worker, argument^)
        if not child.handle:
            # No child owns the work. Unwinding drops the unused reservation.
            raise Error("spawn rejected")
        return Running(child.handle.take(), reservation.take().begin_dispatch())
