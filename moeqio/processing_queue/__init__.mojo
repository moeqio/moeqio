"""Opt-in bounded FIFO with processing acknowledgements on one cooperative executor."""
from std.memory import ArcPointer
from moeqio.bounded_queue import (
    BoundedQueue,
    RecvResult,
    SendResult,
    SendStatus,
)
from moeqio.stored_wake import StoredWake


@fieldwise_init
struct _State[T: Movable & Deinitable](Movable):
    var fifo: BoundedQueue[Self.T]
    var unfinished: Int
    var completed: StoredWake


struct ProcessingQueue[T: Movable & Deinitable](Copyable, Movable):
    """Copies share the FIFO, the unfinished count, and stable waiter storage.

    Parameters:
        T: Element type.
    """

    var _state: ArcPointer[_State[Self.T]]

    def __init__(out self, capacity: Int) raises:
        """Initialize ProcessingQueue using the supplied configuration.

        Args:
            capacity: Maximum number of slots.

        Raises:
            Propagates errors from the underlying processing queue operations.
        """
        self._state = ArcPointer(
            _State[Self.T](BoundedQueue[Self.T](capacity), 0, StoredWake())
        )

    def try_send(self, var value: Self.T) -> SendResult[Self.T]:
        """Try send for ProcessingQueue.

        Args:
            value: Value (Self.T) transferred to the callee.

        Returns:
            The SendResult[Self.T] result of `try_send`.
        """
        var result = self._state[].fifo.try_send(value^)
        if result.status == SendStatus.sent:
            self._state[].unfinished += 1
        return result^

    def try_recv(self) -> RecvResult[Self.T]:
        """Try recv for ProcessingQueue.

        Returns:
            The RecvResult[Self.T] result of `try_recv`.
        """
        return self._state[].fifo.try_recv()

    def close(self):
        """Close for ProcessingQueue."""
        self._state[].fifo.close()

    def task_done(self) raises:
        """Acknowledge one accepted item; not tied to an item or a worker.

        Raises:
            Reported failures include: task_done called too many times.
        """
        if self._state[].unfinished == 0:
            raise Error("task_done called too many times")
        self._state[].unfinished -= 1
        if self._state[].unfinished == 0:
            self._state[].completed.notify_waiters()

    def join(self) -> Bool:
        """If work remains, park the calling child until zero; False on cancelled wait.

        Returns:
            The Bool result of `join`.
        """
        if self._state[].unfinished == 0:
            return True
        return self._state[].completed.wait()
