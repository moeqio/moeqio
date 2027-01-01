"""Opt-in producer lifetime for a channel on one cooperative thread.

Use weak_channel rather than retaining a Channel factory. Producer expiration
revokes promotion, not the queue: closure remains explicit. Choose
last_producer_channel instead to close and wake receivers on final drop.
"""
from std.memory import ArcPointer
from moeqio.channel_endpoints import Channel, Receiver, Sender
from moeqio.channel_wait import WaitResult


@fieldwise_init
struct _Slot[T: Movable & Deinitable](Movable):
    var close_on_last_drop: Bool
    var producers: Int
    var sender: Optional[Sender[Self.T]]


struct RegistrySender[T: Movable & Deinitable](Copyable):
    """Registry sender with _slot.

    Parameters:
        T: Element type.
    """

    var _slot: ArcPointer[_Slot[Self.T]]

    def __init__(out self, var slot: ArcPointer[_Slot[Self.T]]):
        """Initialize RegistrySender using the supplied configuration.

        Args:
            slot: Slot (ArcPointer[_Slot[Self.T]]) transferred to the callee.
        """
        self._slot = slot^
        self._slot[].producers += 1

    def __init__(out self, *, copy: Self):
        """Initialize RegistrySender using the supplied configuration.

        Args:
            copy: Copy (Self).
        """
        self = Self(copy._slot.copy())

    def __deinit__(deinit self):
        """Deinit for RegistrySender."""
        self._slot[].producers -= 1
        if self._slot[].producers == 0:
            if self._slot[].close_on_last_drop:
                self._slot[].sender.value().close()
            self._slot[].sender = None

    def downgrade(self) -> WeakSender[Self.T]:
        """Downgrade for RegistrySender.

        Returns:
            The WeakSender[Self.T] result of `downgrade`.
        """
        return WeakSender[Self.T](self._slot.copy())

    def send_wait(self, var value: Self.T) -> WaitResult[Self.T]:
        """Send wait for RegistrySender.

        Args:
            value: Value (Self.T) transferred to the callee.

        Returns:
            The WaitResult[Self.T] result of `send_wait`.
        """
        return self._slot[].sender.value().send_wait(value^)


@fieldwise_init
struct WeakSender[T: Movable & Deinitable](Copyable):
    """Weak sender with _slot.

    Parameters:
        T: Element type.
    """

    var _slot: ArcPointer[_Slot[Self.T]]

    def upgrade(self) -> Optional[RegistrySender[Self.T]]:
        """Upgrade for WeakSender.

        Returns:
            The Optional[RegistrySender[Self.T]] result of `upgrade`.
        """
        if not self._slot[].sender:
            return None
        return Optional(RegistrySender[Self.T](self._slot.copy()))


def _registry_channel[
    T: Movable & Deinitable
](capacity: Int, close_on_last_drop: Bool) raises -> Tuple[
    RegistrySender[T], Receiver[T]
]:
    var channel = Channel[T](capacity)
    var slot = ArcPointer(
        _Slot[T](close_on_last_drop, 0, Optional(channel.sender()))
    )
    return (RegistrySender[T](slot^), channel.receiver())


def weak_channel[
    T: Movable & Deinitable
](capacity: Int) raises -> Tuple[RegistrySender[T], Receiver[T]]:
    """Weak channel for channel weak sender.

    Parameters:
        T: Element type.

    Args:
        capacity: Maximum number of slots.

    Returns:
        The Tuple[RegistrySender[T], Receiver[T]] result of `weak_channel`.

    Raises:
        Propagates errors from the underlying channel weak sender operations.
    """
    return _registry_channel[T](capacity, False)


def last_producer_channel[
    T: Movable & Deinitable
](capacity: Int) raises -> Tuple[RegistrySender[T], Receiver[T]]:
    """Dropping the last producer closes the queue; buffered items precede EOF.

    Parameters:
        T: Element type.

    Args:
        capacity: Maximum number of slots.

    Returns:
        The Tuple[RegistrySender[T], Receiver[T]] result of `last_producer_channel`.

    Raises:
        Propagates errors from the underlying channel weak sender operations.
    """
    return _registry_channel[T](capacity, True)
