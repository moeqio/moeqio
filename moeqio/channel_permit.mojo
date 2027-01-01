"""Immediate single-executor admission: free + reserved + buffered = capacity.

A permit reserves capacity, not FIFO position. Close rejects new grants but
existing permits can still send; dropping one without sending refunds its slot.
This module neither registers nor wakes waiters.
"""

from std.memory import ArcPointer
from std.os import abort
from moeqio.bounded_queue import (
    BoundedQueue,
    RecvResult,
    RecvStatus,
    SendResult,
    SendStatus,
)


struct _State[T: Movable & Deinitable](Movable):
    var fifo: BoundedQueue[Self.T]
    var free: Int
    var reserved: Int
    var closed: Bool

    def __init__(out self, capacity: Int) raises:
        self.fifo = BoundedQueue[Self.T](capacity)
        self.free = capacity
        self.reserved = 0
        self.closed = False


@fieldwise_init
struct Permit[T: Movable & Deinitable](Movable):
    """Permit with _state, _unused.

    Parameters:
        T: Element type.
    """

    var _state: ArcPointer[_State[Self.T]]
    var _unused: Bool

    def __deinit__(deinit self):
        """Deinit for Permit."""
        if self._unused:
            self._state[].reserved -= 1
            self._state[].free += 1

    def send(var self, var value: Self.T):
        """Send for Permit.

        Args:
            value: Value (Self.T) transferred to the callee.
        """
        # No suspension: exchange an outstanding right for one buffered item.
        if self._state[].fifo.try_send(value^).status != SendStatus.sent:
            abort("reserved slot unavailable")
        self._state[].reserved -= 1
        self._unused = False


@fieldwise_init
struct PermitBatch[T: Movable & Deinitable](Movable):
    """Permit batch with _state, _remaining.

    Parameters:
        T: Element type.
    """

    var _state: ArcPointer[_State[Self.T]]
    var _remaining: Int

    def next_permit(mut self) -> Optional[Permit[Self.T]]:
        """Next permit for PermitBatch.

        Returns:
            The Optional[Permit[Self.T]] result of `next_permit`.
        """
        # Transfer ownership of one reserved slot; no new admission check.
        if self._remaining == 0:
            return None
        self._remaining -= 1
        return Permit[Self.T](self._state.copy(), True)

    def __deinit__(deinit self):
        """Deinit for PermitBatch."""
        self._state[].reserved -= self._remaining
        self._state[].free += self._remaining


struct Channel[T: Movable & Deinitable](Movable):
    """Channel with _state.

    Parameters:
        T: Element type.
    """

    var _state: ArcPointer[_State[Self.T]]

    def __init__(out self, capacity: Int) raises:
        """Initialize Channel using the supplied configuration.

        Args:
            capacity: Maximum number of slots.

        Raises:
            Propagates errors from the underlying channel permit operations.
        """
        self._state = ArcPointer(_State[Self.T](capacity))

    def try_reserve(self) -> Optional[Permit[Self.T]]:
        """Try reserve for Channel.

        Returns:
            The Optional[Permit[Self.T]] result of `try_reserve`.
        """
        if self._state[].closed or self._state[].free == 0:
            return None
        self._state[].free -= 1
        self._state[].reserved += 1
        return Permit[Self.T](self._state.copy(), True)

    def try_reserve_many(self, n: Int) -> Optional[PermitBatch[Self.T]]:
        """Reserve all n slots immediately, or none. Counts must be positive.

        Args:
            n: N (Int).

        Returns:
            The Optional[PermitBatch[Self.T]] result of `try_reserve_many`.
        """
        if n <= 0 or self._state[].closed or n > self._state[].free:
            return None
        self._state[].free -= n
        self._state[].reserved += n
        return PermitBatch[Self.T](self._state.copy(), n)

    def try_send(self, var value: Self.T) -> SendResult[Self.T]:
        """Try send for Channel.

        Args:
            value: Value (Self.T) transferred to the callee.

        Returns:
            The SendResult[Self.T] result of `try_send`.
        """
        if self._state[].closed:
            return SendResult[Self.T](SendStatus.closed, Optional(value^))
        var grant = self.try_reserve()
        if not grant:
            return SendResult[Self.T](SendStatus.full, Optional(value^))
        grant.take().send(value^)
        return SendResult[Self.T](SendStatus.sent, None)

    def try_recv(self) -> RecvResult[Self.T]:
        """Try recv for Channel.

        Returns:
            The RecvResult[Self.T] result of `try_recv`.
        """
        var result = self._state[].fifo.try_recv()
        if result.status == RecvStatus.received:
            self._state[].free += 1
        elif self._state[].closed and self._state[].reserved == 0:
            return RecvResult[Self.T](RecvStatus.closed, None)
        return result^

    def close(self):
        """Close for Channel."""
        # Close admission, not storage: older rights can still commit.
        self._state[].closed = True
