"""Root-owned admission and drain for a group of scheduled workers."""
from moeqio.scheduled_worker import Worker, WorkerHost
from moeqio.task_scope import _Tasks


def _turn(unused: Int) raises:
    pass


struct ScheduledGroup:
    """Scheduled group with _host, _tasks, _keys, _closed."""

    var _host: WorkerHost
    var _tasks: _Tasks
    var _keys: List[String]
    var _closed: Bool

    def __init__(out self, tasks: _Tasks, capacity: Int) raises:
        """Initialize ScheduledGroup using the supplied configuration.

        Args:
            tasks: Tasks (_Tasks).
            capacity: Maximum number of slots.

        Raises:
            Propagates errors from the underlying scheduled shutdown operations.
        """
        self._host = WorkerHost(tasks, capacity)
        self._tasks = tasks.copy()
        self._keys = List[String]()
        self._closed = False

    def register(
        mut self,
        var key: String,
        first: UInt64,
        period: UInt64,
        worker: Worker,
        argument: Int,
    ) raises:
        """Register a method and path pattern under the supplied route ID.

        Args:
            key: Lookup key transferred to the callee.
            first: First (UInt64).
            period: Period (UInt64).
            worker: Callback to run on the submitted argument.
            argument: Value passed to the callback.

        Raises:
            Reported failures include: schedule group closed.
        """
        if self._closed:
            raise Error("schedule group closed")
        self._host.register(key.copy(), first, period, worker, argument)
        self._keys.append(key^)

    def dispatch(mut self, now: UInt64) raises -> Bool:
        """Dispatch for ScheduledGroup.

        Args:
            now: Now (UInt64).

        Returns:
            The Bool result of `dispatch`.

        Raises:
            Reported failures include: scheduler turn unavailable.
        """
        if self._closed:
            return False
        self._host.dispatch(now)
        # FIFO ready queue: every admitted callback gets its first turn before
        # control returns to the service. Reserve one scope slot for this marker.
        var marker = self._tasks.spawn_tracked(_turn, 0)
        if not marker.handle:
            raise Error("scheduler turn unavailable")
        self._tasks.wait_exited(marker.handle.value())
        return True

    def close_admission(mut self):
        """Close admission for ScheduledGroup."""
        self._closed = True

    def join(mut self, key: String) raises:
        """Join for ScheduledGroup.

        Args:
            key: Lookup key.

        Raises:
            Propagates errors from the underlying scheduled shutdown operations.
        """
        self._host.join(key)

    def drain(mut self) raises:
        """Drain for ScheduledGroup.

        Raises:
            Propagates errors from the underlying scheduled shutdown operations.
        """
        self.close_admission()
        while self._keys:
            _ = self._host.cancel(self._keys[len(self._keys) - 1])
            _ = self._keys.pop()
