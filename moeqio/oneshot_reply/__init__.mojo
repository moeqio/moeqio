"""One owned reply on one cooperative executor. Neither endpoint is cloneable."""
from std.ffi import external_call
from std.memory import ArcPointer


comptime _Wake = def() thin -> None


def _wake():
    external_call["ms_notify", NoneType]()


@fieldwise_init
struct _Slot[T: Movable & Deinitable](Movable):
    var value: Optional[Self.T]
    var sender_open: Bool
    var receiver_open: Bool
    var waiting: Optional[_Wake]


@fieldwise_init
struct ReplySender[T: Movable & Deinitable](Movable):
    """Reply sender with _slot.

    Parameters:
        T: Element type.
    """

    var _slot: ArcPointer[_Slot[Self.T]]

    def __deinit__(deinit self):
        """Deinit for ReplySender."""
        self._slot[].sender_open = False
        if self._slot[].waiting:
            self._slot[].waiting.value()()

    def send(var self, var value: Self.T) -> Optional[Self.T]:
        """Consume the endpoint. Return the original value if nobody can take it.

        Args:
            value: Value (Self.T) transferred to the callee.

        Returns:
            The Optional[Self.T] result of `send`.
        """
        if not self._slot[].receiver_open:
            return Optional(value^)
        self._slot[].value = Optional(value^)
        return None


@fieldwise_init
struct ReplyReceiver[T: Movable & Deinitable](Movable):
    """Reply receiver with _slot.

    Parameters:
        T: Element type.
    """

    var _slot: ArcPointer[_Slot[Self.T]]

    def __deinit__(deinit self):
        """Deinit for ReplyReceiver."""
        self._slot[].receiver_open = False
        self._slot[].waiting = None

    def close(var self):
        """Consume the receiver without taking a reply."""
        pass

    def receive_ready(var self) raises -> Optional[Self.T]:
        """Consume without parking; pending is a caller error, not closed.

        Returns:
            The Optional[Self.T] result of `receive_ready`.

        Raises:
            Reported failures include: reply still pending.
        """
        if self._slot[].sender_open:
            raise Error("reply still pending")
        if self._slot[].value:
            return Optional(self._slot[].value.take())
        return None

    def receive(var self) raises -> Optional[Self.T]:
        """Consume in a task child. None means the sender closed without sending.

        Returns:
            The Optional[Self.T] result of `receive`.

        Raises:
            Reported failures include: reply wait interrupted.
        """
        while self._slot[].sender_open:
            self._slot[].waiting = Optional[_Wake](_wake)
            if not external_call["ms_park", Int]():
                raise Error("reply wait interrupted")
        return self^.receive_ready()


@fieldwise_init
struct ReplyPair[T: Movable & Deinitable](Movable):
    """Reply pair with sender, receiver.

    Parameters:
        T: Element type.
    """

    var sender: Optional[ReplySender[Self.T]]
    """Sender for ReplyPair."""
    var receiver: Optional[ReplyReceiver[Self.T]]
    """Receiver for ReplyPair."""


def reply_pair[T: Movable & Deinitable]() -> ReplyPair[T]:
    """Reply pair for oneshot reply.

    Parameters:
        T: Element type.

    Returns:
        The ReplyPair[T] result of `reply_pair`.
    """
    var slot = ArcPointer(_Slot[T](None, True, True, None))
    return ReplyPair[T](
        Optional(ReplySender[T](slot.copy())), Optional(ReplyReceiver[T](slot^))
    )
