"""Bounded queue: SendStatus, RecvStatus, SendResult, RecvResult, BoundedQueue."""


@fieldwise_init
struct SendStatus(Equatable, ImplicitlyCopyable):
    """Send status with code."""

    var code: Int
    """Code for SendStatus."""
    comptime sent = Self(0)
    """The queue accepted the item; ownership passed to the receiver side."""
    comptime full = Self(1)
    """No slot was available. Recover the item from the send result before retrying."""
    comptime closed = Self(2)
    """Closed for SendStatus."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self.code == other.code


@fieldwise_init
struct RecvStatus(Equatable, ImplicitlyCopyable):
    """Recv status with code."""

    var code: Int
    """Code for RecvStatus."""
    comptime received = Self(0)
    """Received for RecvStatus."""
    comptime empty = Self(1)
    """Empty for RecvStatus."""
    comptime closed = Self(2)
    """Closed for RecvStatus."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self.code == other.code


@fieldwise_init
struct SendResult[T: Movable & Deinitable](Movable):
    """Send result with status, value.

    Parameters:
        T: Element type.
    """

    var status: SendStatus
    """Status for SendResult."""
    var value: Optional[Self.T]
    """Value for SendResult."""


@fieldwise_init
struct RecvResult[T: Movable & Deinitable](Movable):
    """Recv result with status, value.

    Parameters:
        T: Element type.
    """

    var status: RecvStatus
    """Status for RecvResult."""
    var value: Optional[Self.T]
    """Value for RecvResult."""


struct BoundedQueue[T: Movable & Deinitable](Movable):
    """Single-threaded fixed-capacity FIFO; close drains existing items.

    Parameters:
        T: Element type.
    """

    var _slots: List[Optional[Self.T]]
    var _head: Int
    var _tail: Int
    var _size: Int
    var _closed: Bool

    def __init__(out self, capacity: Int) raises:
        """Initialize BoundedQueue using the supplied configuration.

        Args:
            capacity: Maximum number of slots.

        Raises:
            Reported failures include: queue capacity must be positive.
        """
        if capacity <= 0:
            raise Error("queue capacity must be positive")
        self._slots = List[Optional[Self.T]](capacity=capacity)
        for _ in range(capacity):
            self._slots.append(None)
        self._head = 0
        self._tail = 0
        self._size = 0
        self._closed = False

    def try_send(mut self, var value: Self.T) -> SendResult[Self.T]:
        """Try send for BoundedQueue.

        Args:
            value: Value (Self.T) transferred to the callee.

        Returns:
            The SendResult[Self.T] result of `try_send`.
        """
        if self._closed:
            return SendResult[Self.T](SendStatus.closed, Optional(value^))
        if self._size == len(self._slots):
            return SendResult[Self.T](SendStatus.full, Optional(value^))
        self._slots[self._tail] = Optional(value^)
        self._tail = (self._tail + 1) % len(self._slots)
        self._size += 1
        return SendResult[Self.T](SendStatus.sent, None)

    def try_recv(mut self) -> RecvResult[Self.T]:
        """Try recv for BoundedQueue.

        Returns:
            The RecvResult[Self.T] result of `try_recv`.
        """
        if self._size == 0:
            if self._closed:
                return RecvResult[Self.T](RecvStatus.closed, None)
            return RecvResult[Self.T](RecvStatus.empty, None)
        var value = self._slots[self._head].take()
        self._head = (self._head + 1) % len(self._slots)
        self._size -= 1
        return RecvResult[Self.T](RecvStatus.received, Optional(value^))

    def try_recv_many(
        mut self, mut buffer: List[Self.T], limit: Int
    ) raises -> Int:
        """Append up to limit available FIFO items without waiting. Return the count.

        Zero does not distinguish open-empty from closed-drained; use try_recv
        when the terminal status matters. A negative limit leaves both unchanged.

        Args:
            buffer: Buffer (List[Self.T]).
            limit: Upper bound for the operation.

        Returns:
            The Int result of `try_recv_many`.

        Raises:
            Reported failures include: negative receive limit.
        """
        if limit < 0:
            raise Error("negative receive limit")
        var count = min(limit, self._size)
        for _ in range(count):
            var item = self.try_recv()
            buffer.append(item.value.take())
        return count

    def close(mut self):
        """Close for BoundedQueue."""
        self._closed = True


@fieldwise_init
struct _Pending[T: Movable & Deinitable](Movable):
    var priority: Int
    var value: Optional[Self.T]


struct BoundedPriorityQueue[T: Movable & Deinitable](Movable):
    """Local bounded queue. Lower priorities drain first; equal keys are FIFO.

    Parameters:
        T: Element type.
    """

    var _pending: List[_Pending[Self.T]]
    var _capacity: Int
    var _closed: Bool

    def __init__(out self, capacity: Int) raises:
        """Initialize BoundedPriorityQueue using the supplied configuration.

        Args:
            capacity: Maximum number of slots.

        Raises:
            Reported failures include: queue capacity must be positive.
        """
        if capacity <= 0:
            raise Error("queue capacity must be positive")
        self._pending = List[_Pending[Self.T]](capacity=capacity)
        self._capacity = capacity
        self._closed = False

    def try_send(
        mut self, priority: Int, var value: Self.T
    ) -> SendResult[Self.T]:
        """Try send for BoundedPriorityQueue.

        Args:
            priority: Priority (Int).
            value: Value (Self.T) transferred to the callee.

        Returns:
            The SendResult[Self.T] result of `try_send`.
        """
        if self._closed:
            return SendResult[Self.T](SendStatus.closed, Optional(value^))
        if len(self._pending) == self._capacity:
            return SendResult[Self.T](SendStatus.full, Optional(value^))
        self._pending.append(_Pending[Self.T](priority, Optional(value^)))
        return SendResult[Self.T](SendStatus.sent, None)

    def try_recv(mut self) -> RecvResult[Self.T]:
        """Try recv for BoundedPriorityQueue.

        Returns:
            The RecvResult[Self.T] result of `try_recv`.
        """
        if not self._pending:
            return RecvResult[Self.T](
                RecvStatus.closed if self._closed else RecvStatus.empty, None
            )
        # Position encodes relative admission sequence, without a wrapping counter.
        var best = 0
        for i in range(1, len(self._pending)):
            if self._pending[i].priority < self._pending[best].priority:
                best = i
        var item = self._pending.pop(best)
        return RecvResult[Self.T](
            RecvStatus.received, Optional(item.value.take())
        )

    def close(mut self):
        """Close for BoundedPriorityQueue."""
        self._closed = True
