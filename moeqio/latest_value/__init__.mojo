"""Single-owner synchronous latest-value store; no wait registration."""

from std.memory import ArcPointer


@fieldwise_init
struct LatestReader(Movable):
    """Latest reader with _owner, _seen."""

    var _owner: ArcPointer[UInt8]
    var _seen: UInt64


@fieldwise_init
struct LatestPoll[T: Copyable & Deinitable](Movable):
    """Latest poll with value, closed.

    Parameters:
        T: Element type.
    """

    var value: Optional[Self.T]
    """Value for LatestPoll."""
    var closed: Bool
    """Closed for LatestPoll."""


struct LatestValue[T: Copyable & Deinitable](Movable):
    """Latest value with _owner, _generation, _value, _closed.

    Parameters:
        T: Element type.
    """

    var _owner: ArcPointer[UInt8]
    var _generation: UInt64
    var _value: Optional[Self.T]
    var _closed: Bool

    def __init__(out self):
        """Initialize LatestValue using the supplied configuration."""
        self._owner = ArcPointer(UInt8(0))
        self._generation = 0
        self._value = None
        self._closed = False

    def reader(self) -> LatestReader:
        """Reader for LatestValue.

        Returns:
            The LatestReader result of `reader`.
        """
        return LatestReader(self._owner.copy(), 0)

    def publish(mut self, var value: Self.T) raises:
        """Publish for LatestValue.

        Args:
            value: Value (Self.T) transferred to the callee.

        Raises:
            Reported failures include: latest-value store is closed; latest-value generation exhausted.
        """
        if self._closed:
            raise Error("latest-value store is closed")
        if self._generation == UInt64.max:
            raise Error("latest-value generation exhausted")
        self._value = value^
        self._generation += 1

    def poll(self, mut reader: LatestReader) raises -> LatestPoll[Self.T]:
        """Poll for LatestValue.

        Args:
            reader: Reader (LatestReader).

        Returns:
            The LatestPoll[Self.T] result of `poll`.

        Raises:
            Reported failures include: reader belongs to another latest-value store.
        """
        if Pointer(to=reader._owner[]) != Pointer(to=self._owner[]):
            raise Error("reader belongs to another latest-value store")
        if reader._seen != self._generation:
            reader._seen = self._generation
            return LatestPoll[Self.T](self._value.copy(), False)
        return LatestPoll[Self.T](None, self._closed)

    def close(mut self):
        """Close for LatestValue."""
        self._closed = True
