"""Bounded completion-order fan-out on the single cooperative executor."""
from moeqio.channel_endpoints import Channel, Receiver, Sender
from moeqio.task_scope import _Scope, _Tasks, task_scope
from moeqio.task_result import spawn_result


@fieldwise_init
struct Completion[R: Movable & Deinitable](Movable):
    """Completion with id, value.

    Parameters:
        R: R (Movable & Deinitable).
    """

    var id: Int
    """Id for Completion."""
    var value: Self.R
    """Value for Completion."""


@fieldwise_init
struct _Job[A: Movable & Deinitable, R: Movable & Deinitable](Movable):
    var id: Int
    var worker: def(var Self.A) raises thin -> Self.R
    var arg: Optional[Self.A]
    var sender: Sender[Completion[Self.R]]


def _publish[
    A: Movable & Deinitable, R: Movable & Deinitable
](var job: _Job[A, R]) raises:
    var value = job.worker(job.arg.take())
    # Admission reserves the slot through delivery. This never waits for space.
    _ = job.sender.send_wait(Completion[R](job.id, value^))


def _receive[
    R: Movable & Deinitable
](var rx: Receiver[Completion[R]]) raises -> Completion[R]:
    var got = rx.recv_wait()
    if not got.value:
        raise Error("completion receive cancelled")
    return got.value.take()


@fieldwise_init
struct CompletionQueue[R: Movable & Deinitable](Movable):
    """Completion queue with _tasks, _channel, _capacity, _pending.

    Parameters:
        R: R (Movable & Deinitable).
    """

    var _tasks: _Tasks
    var _channel: Channel[Completion[Self.R]]
    var _capacity: Int
    var _pending: Int

    def spawn[
        A: Movable & Deinitable
    ](
        mut self,
        id: Int,
        worker: def(var A) raises thin -> Self.R,
        var argument: A,
    ) -> Optional[A]:
        """Spawn for CompletionQueue.

        Parameters:
            A: A (Movable & Deinitable).

        Args:
            id: Id (Int).
            worker: Callback to run on the submitted argument.
            argument: Value passed to the callback transferred to the callee.

        Returns:
            The Optional[A] result of `spawn`.
        """
        if self._pending == self._capacity:
            return Optional(argument^)
        var rejected = self._tasks.spawn(
            _publish[A, Self.R],
            _Job[A, Self.R](
                id, worker, Optional(argument^), self._channel.sender()
            ),
        )
        if rejected:
            var job = rejected.take()
            return Optional(job.arg.take())
        self._pending += 1
        return None

    def take_next(mut self) raises -> Completion[Self.R]:
        """Take next for CompletionQueue.

        Returns:
            The Completion[Self.R] result of `take_next`.

        Raises:
            Reported failures include: no pending completion; completion receive rejected.
        """
        if self._pending == 0:
            raise Error("no pending completion")
        # Root cannot park on a channel. Wait on one receiver child, never on
        # a particular producer. The private scope reserves its extra slot.
        var reader = spawn_result(
            self._tasks, _receive[Self.R], self._channel.receiver()
        )
        if not reader.handle:
            raise Error("completion receive rejected")
        var result = reader.handle.value().take()
        self._pending -= 1
        return result^


@fieldwise_init
struct _CompletionScope[R: Movable & Deinitable](Movable):
    var capacity: Int
    var scope: _Scope

    def __enter__(self) raises -> CompletionQueue[Self.R]:
        var channel = Channel[Completion[Self.R]](self.capacity)
        return CompletionQueue[Self.R](
            self.scope.__enter__(), channel^, self.capacity, 0
        )

    def __exit__(self) raises:
        self.scope.__exit__()

    def __exit__(self, err: Error) -> Bool:
        return self.scope.__exit__(err)


def completion_scope[
    R: Movable & Deinitable
](capacity: Int) raises -> _CompletionScope[R]:
    """Completion scope for completion queue.

    Parameters:
        R: R (Movable & Deinitable).

    Args:
        capacity: Maximum number of slots.

    Returns:
        The _CompletionScope[R] result of `completion_scope`.

    Raises:
        Reported failures include: invalid completion capacity.
    """
    if capacity <= 0 or capacity == Int.max:
        raise Error("invalid completion capacity")
    return _CompletionScope[R](capacity, task_scope(capacity + 1))
