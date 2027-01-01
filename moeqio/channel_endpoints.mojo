"""Owning endpoints for one cooperative executor thread.

Construct `Channel[T](capacity)` (raises for nonpositive capacity), then use
`channel.sender()` and `channel.receiver()`. Use `.copy()` to clone either
endpoint. Dropping an endpoint does not close the channel; close explicitly.
The final owner destroys any undrained values. Atomic reference counting only
protects lifetime: cross-thread sharing of ARC data is read-only, and send,
receive and close all mutate the queue. Do not use endpoints across threads.
"""

from std.ffi import external_call
from std.memory import ArcPointer
from moeqio.bounded_queue import BoundedQueue
from moeqio.channel_wait import WaitChannel, WaitResult, WaitStatus


@fieldwise_init
struct _Shared[T: Movable & Deinitable](Copyable):
    var queue: ArcPointer[BoundedQueue[Self.T]]
    # Endpoint count, not ARC ownership: factories and receivers also pin the queue.
    var senders: ArcPointer[Int]

    def _adapter(self) -> WaitChannel[Self.T]:
        # The adapter borrows the pointee only within individual queue
        # attempts. Its untracked pointer must not outlive this ARC owner.
        return WaitChannel[Self.T](
            Pointer(to=self.queue[]).unsafe_origin_cast[MutUntrackedOrigin]()
        )


struct Sender[T: Movable & Deinitable](Copyable):
    """Sender with _shared.

    Parameters:
        T: Element type.
    """

    var _shared: _Shared[Self.T]

    def __init__(out self, var shared: _Shared[Self.T]):
        """Initialize Sender using the supplied configuration.

        Args:
            shared: Shared (_Shared[Self.T]) transferred to the callee.
        """
        self._shared = shared^
        self._shared.senders[] += 1

    def __init__(out self, *, copy: Self):
        """Initialize Sender using the supplied configuration.

        Args:
            copy: Copy (Self).
        """
        self = Self(copy._shared.copy())

    def __deinit__(deinit self):
        """Deinit for Sender."""
        self._shared.senders[] -= 1

    def strong_count(self) -> Int:
        """Live sender endpoints on this executor, independent of explicit close.

        Returns:
            The Int result of `strong_count`.
        """
        return self._shared.senders[]

    def is_closed(self) -> Bool:
        """True once admissions close, not merely when all slots are occupied.

        Returns:
            The Bool result of `is_closed`.
        """
        return self._shared.queue[]._closed

    def wait_closed(self) -> WaitStatus:
        """Wait in a cooperative child for explicit close, without consuming data.

        Cancellation takes precedence. An already closed channel needs no park.

        Returns:
            The WaitStatus result of `wait_closed`.
        """
        var pin = self._shared.copy()
        while True:
            if external_call["ms_cancelled", Int]():
                return WaitStatus.cancelled
            if pin.queue[]._closed:
                return WaitStatus.closed
            # No scheduling point between the check and registration. Other
            # queue operations also notify, so recheck on every normal wake.
            if not external_call["ms_park", Int]():
                return WaitStatus.cancelled

    def same_channel(self, other: Self) -> Bool:
        """Compare the owned queues without inspecting contents or close state.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `same_channel`.
        """
        return Pointer(to=self._shared.queue[]) == Pointer(
            to=other._shared.queue[]
        )

    def send_wait(self, var value: Self.T) -> WaitResult[Self.T]:
        """Send wait for Sender.

        Args:
            value: Value (Self.T) transferred to the callee.

        Returns:
            The WaitResult[Self.T] result of `send_wait`.
        """
        var pin = self._shared.copy()
        var result = pin._adapter().send_wait(value^)
        _ = pin^
        return result^

    def send_until(
        self, var value: Self.T, deadline_ns: Int
    ) raises -> WaitResult[Self.T]:
        """Send until for Sender.

        Args:
            value: Value (Self.T) transferred to the callee.
            deadline_ns: Absolute monotonic deadline in nanoseconds.

        Returns:
            The WaitResult[Self.T] result of `send_until`.

        Raises:
            Propagates errors from the underlying channel endpoints operations.
        """
        var pin = self._shared.copy()
        var result = pin._adapter().send_until(value^, deadline_ns)
        _ = pin^
        return result^

    def close(self):
        """Close for Sender."""
        var pin = self._shared.copy()
        pin._adapter().close()
        _ = pin^


@fieldwise_init
struct Receiver[T: Movable & Deinitable](Copyable, Sized):
    """Receiver with _shared.

    Parameters:
        T: Element type.
    """

    var _shared: _Shared[Self.T]

    def close(self):
        """Stop admissions and wake waiters; buffered values remain drainable.
        """
        self._shared._adapter().close()

    def sender_strong_count(self) -> Int:
        """Live senders; zero is not EOF because the factory can issue more.

        Returns:
            The Int result of `sender_strong_count`.
        """
        return self._shared.senders[]

    def is_closed(self) -> Bool:
        """True once admissions close, even while buffered values remain.

        Returns:
            The Bool result of `is_closed`.
        """
        return self._shared.queue[]._closed

    def __len__(self) -> Int:
        """Number of buffered values, including those still drainable after close.

        Returns:
            The Int result of `__len__`.
        """
        return self._shared.queue[]._size

    def is_empty(self) -> Bool:
        """True if there are no buffered values; not an end-of-stream test.

        Returns:
            The Bool result of `is_empty`.
        """
        return len(self) == 0

    def capacity(self) -> Int:
        """Unoccupied slots. Even after close this is not a promise of admission.

        Returns:
            The Int result of `capacity`.
        """
        # Base endpoints have no outstanding permits.
        return self.max_capacity() - len(self)

    def max_capacity(self) -> Int:
        """Fixed slot count configured at construction.

        Returns:
            The Int result of `max_capacity`.
        """
        return len(self._shared.queue[]._slots)

    def recv_wait(self) -> WaitResult[Self.T]:
        """Recv wait for Receiver.

        Returns:
            The WaitResult[Self.T] result of `recv_wait`.
        """
        var pin = self._shared.copy()
        var result = pin._adapter().recv_wait()
        _ = pin^
        return result^


struct Channel[T: Movable & Deinitable](Movable):
    """Channel with _shared.

    Parameters:
        T: Element type.
    """

    var _shared: _Shared[Self.T]

    def __init__(out self, capacity: Int) raises:
        """Initialize Channel using the supplied configuration.

        Args:
            capacity: Maximum number of slots.

        Raises:
            Propagates errors from the underlying channel endpoints operations.
        """
        self._shared = _Shared[Self.T](
            ArcPointer(BoundedQueue[Self.T](capacity)), ArcPointer(Int(0))
        )

    def sender(self) -> Sender[Self.T]:
        """Sender for Channel.

        Returns:
            The Sender[Self.T] result of `sender`.
        """
        return Sender[Self.T](self._shared.copy())

    def receiver(self) -> Receiver[Self.T]:
        """Receiver for Channel.

        Returns:
            The Receiver[Self.T] result of `receiver`.
        """
        return Receiver[Self.T](self._shared.copy())
