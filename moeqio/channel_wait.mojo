"""Channel wait: WaitStatus, WaitResult, WaitChannel."""

from std.ffi import external_call
from moeqio.bounded_queue import BoundedQueue, RecvStatus, SendStatus


@fieldwise_init
struct WaitStatus(Equatable, ImplicitlyCopyable):
    """Wait status with code."""

    var code: Int
    """Code for WaitStatus."""
    comptime committed = Self(0)
    """Committed for WaitStatus."""
    comptime cancelled = Self(1)
    """Cancelled for WaitStatus."""
    comptime closed = Self(2)
    """Closed for WaitStatus."""
    comptime timed_out = Self(3)
    """Timed out for WaitStatus."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self.code == other.code


@fieldwise_init
struct WaitResult[T: Movable & Deinitable](Movable):
    """Wait result with status, value.

    Parameters:
        T: Element type.
    """

    var status: WaitStatus
    """Status for WaitResult."""
    var value: Optional[Self.T]
    """Value for WaitResult."""


@fieldwise_init
struct WaitChannel[T: Movable & Deinitable](Movable):
    """Non-owning first-CLI adapter. Keep the queue alive at a stable address
    until all operations return. Only use on one cooperative executor thread;
    ms_park is the only scheduling point between attempts. ms_notify must make
    parked peers eligible to retry, including all waiters on close.

    Parameters:
        T: Element type.
    """

    var _queue: Pointer[BoundedQueue[Self.T], MutUntrackedOrigin]

    def send_wait(self, var value: Self.T) -> WaitResult[Self.T]:
        """Send wait for WaitChannel.

        Args:
            value: Value (Self.T) transferred to the callee.

        Returns:
            The WaitResult[Self.T] result of `send_wait`.
        """
        while True:
            if external_call["ms_cancelled", Int]():
                return WaitResult[Self.T](
                    WaitStatus.cancelled, Optional(value^)
                )
            var r = self._queue[].try_send(value^)
            if r.status == SendStatus.sent:
                external_call["ms_notify", NoneType]()
                return WaitResult[Self.T](WaitStatus.committed, None)
            value = r.value.take()
            if r.status == SendStatus.closed:
                return WaitResult[Self.T](WaitStatus.closed, Optional(value^))
            if not external_call["ms_park", Int]():
                return WaitResult[Self.T](
                    WaitStatus.cancelled, Optional(value^)
                )

    def send_until(
        self, var value: Self.T, deadline_ns: Int
    ) raises -> WaitResult[Self.T]:
        """Try immediately, then wait under one absolute CLOCK_MONOTONIC budget.

        Args:
            value: Value (Self.T) transferred to the callee.
            deadline_ns: Absolute monotonic deadline in nanoseconds.

        Returns:
            The WaitResult[Self.T] result of `send_until`.

        Raises:
            Reported failures include: negative send deadline; timed send wait failed; monotonic clock failed.
        """
        if deadline_ns < 0:
            raise Error("negative send deadline")
        while True:
            if external_call["ms_cancelled", Int]():
                return WaitResult[Self.T](
                    WaitStatus.cancelled, Optional(value^)
                )
            var r = self._queue[].try_send(value^)
            if r.status == SendStatus.sent:
                external_call["ms_notify", NoneType]()
                return WaitResult[Self.T](WaitStatus.committed, None)
            value = r.value.take()
            if r.status == SendStatus.closed:
                return WaitResult[Self.T](WaitStatus.closed, Optional(value^))
            var wake = external_call["ms_park_until", Int](deadline_ns)
            if wake == 0:
                return WaitResult[Self.T](
                    WaitStatus.cancelled, Optional(value^)
                )
            if wake == -1:
                raise Error("timed send wait failed")
            var now = external_call["ms_monotonic_ns", Int]()
            if now < 0:
                raise Error("monotonic clock failed")
            if wake == -2 or now >= deadline_ns:
                return WaitResult[Self.T](
                    WaitStatus.timed_out, Optional(value^)
                )

    def recv_wait(self) -> WaitResult[Self.T]:
        """Recv wait for WaitChannel.

        Returns:
            The WaitResult[Self.T] result of `recv_wait`.
        """
        while True:
            if external_call["ms_cancelled", Int]():
                return WaitResult[Self.T](WaitStatus.cancelled, None)
            var r = self._queue[].try_recv()
            if r.status == RecvStatus.received:
                external_call["ms_notify", NoneType]()
                return WaitResult[Self.T](
                    WaitStatus.committed, Optional(r.value.take())
                )
            if r.status == RecvStatus.closed:
                return WaitResult[Self.T](WaitStatus.closed, None)
            if not external_call["ms_park", Int]():
                return WaitResult[Self.T](WaitStatus.cancelled, None)

    def recv_many(self, mut buffer: List[Self.T], limit: Int) raises -> Int:
        """Append available FIFO items, waiting only for the first. Zero is a no-op.

        Args:
            buffer: Buffer (List[Self.T]).
            limit: Upper bound for the operation.

        Returns:
            The Int result of `recv_many`.

        Raises:
            Reported failures include: negative receive limit; receive cancelled.
        """
        if limit < 0:
            raise Error("negative receive limit")
        if limit == 0:
            return 0
        var first = self.recv_wait()
        if first.status == WaitStatus.closed:
            return 0
        if first.status == WaitStatus.cancelled:
            raise Error("receive cancelled")
        buffer.append(first.value.take())
        var n = 1
        while n < limit:
            var next_item = self._queue[].try_recv()
            if next_item.status != RecvStatus.received:
                break
            buffer.append(next_item.value.take())
            n += 1
        # recv_wait notified all parked peers; none can run until we yield.
        return n

    def close(self):
        """Close for WaitChannel."""
        self._queue[].close()
        external_call["ms_notify", NoneType]()
