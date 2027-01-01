"""Synchronous bounded broadcast for a single owner and independent cursors."""

from std.memory import ArcPointer


@fieldwise_init
struct Cursor(Movable):
    """Cursor with _owner, _next."""

    var _owner: ArcPointer[UInt8]
    var _next: UInt64


@fieldwise_init
struct BroadcastPoll[T: Copyable & Deinitable](Movable):
    """Broadcast poll with value, missed, closed.

    Parameters:
        T: Element type.
    """

    var value: Optional[Self.T]
    """Value for BroadcastPoll."""
    var missed: UInt64
    """Missed for BroadcastPoll."""
    var closed: Bool
    """Closed for BroadcastPoll."""


struct Broadcast[T: Copyable & Deinitable](Movable):
    """Broadcast with _owner, _slots, _capacity, _tail, _closed.

    Parameters:
        T: Element type.
    """

    var _owner: ArcPointer[UInt8]
    var _slots: List[Self.T]
    var _capacity: Int
    var _tail: UInt64
    var _closed: Bool

    def __init__(out self, capacity: Int) raises:
        """Initialize Broadcast using the supplied configuration.

        Args:
            capacity: Maximum number of slots.

        Raises:
            Reported failures include: broadcast capacity must be positive.
        """
        if capacity <= 0:
            raise Error("broadcast capacity must be positive")
        self._owner = ArcPointer(UInt8(0))
        self._slots = List[Self.T](capacity=capacity)
        self._capacity = capacity
        self._tail = 0
        self._closed = False

    def subscribe(self) -> Cursor:
        """Subscribe for Broadcast.

        Returns:
            The Cursor result of `subscribe`.
        """
        return Cursor(self._owner.copy(), self._tail)

    def publish(mut self, var value: Self.T) raises:
        """Publish for Broadcast.

        Args:
            value: Value (Self.T) transferred to the callee.

        Raises:
            Reported failures include: broadcast is closed; broadcast sequence exhausted.
        """
        if self._closed:
            raise Error("broadcast is closed")
        if self._tail == UInt64.max:
            raise Error("broadcast sequence exhausted")
        if len(self._slots) < self._capacity:
            self._slots.append(value^)
        else:
            self._slots[Int(self._tail % UInt64(self._capacity))] = value^
        self._tail += 1

    def poll(self, mut cursor: Cursor) raises -> BroadcastPoll[Self.T]:
        """Poll for Broadcast.

        Args:
            cursor: Cursor (Cursor).

        Returns:
            The BroadcastPoll[Self.T] result of `poll`.

        Raises:
            Reported failures include: cursor belongs to another broadcast.
        """
        if Pointer(to=cursor._owner[]) != Pointer(to=self._owner[]):
            raise Error("cursor belongs to another broadcast")
        var oldest = self._tail - UInt64(len(self._slots))
        if cursor._next < oldest:
            var missed = oldest - cursor._next
            cursor._next = oldest
            return BroadcastPoll[Self.T](None, missed, False)
        if cursor._next == self._tail:
            return BroadcastPoll[Self.T](None, 0, self._closed)
        var slot = Int(cursor._next % UInt64(self._capacity))
        cursor._next += 1
        return BroadcastPoll[Self.T](self._slots[slot].copy(), 0, False)

    def close(mut self):
        """Close for Broadcast."""
        self._closed = True
