"""Single-owner trailing delivery. All times use one monotonic clock/unit."""


struct QuietInventory(Movable):
    """Quiet inventory with _interval, _pending, _due, _stopped."""

    var _interval: Int64
    var _pending: Optional[Int64]
    var _due: Int64
    var _stopped: Bool

    def __init__(out self, interval: Int64) raises:
        """Initialize QuietInventory using the supplied configuration.

        Args:
            interval: Interval (Int64).

        Raises:
            Reported failures include: quiet interval must be positive.
        """
        if interval <= 0:
            raise Error("quiet interval must be positive")
        self._interval = interval
        self._pending = None
        self._due = 0
        self._stopped = False

    def observe(mut self, count: Optional[Int64], now: Int64) raises:
        """Supply InventoryWatch.poll() unchanged; None does not rearm.

        Args:
            count: Count (Optional[Int64]).
            now: Now (Int64).

        Raises:
            Reported failures include: quiet inventory stopped; quiet deadline overflow.
        """
        if self._stopped:
            raise Error("quiet inventory stopped")
        if not count:
            return
        if now > Int64.max - self._interval:
            raise Error("quiet deadline overflow")
        self._due = now + self._interval
        self._pending = count

    def deadline(self) -> Optional[Int64]:
        """The owner's next wakeup, or None to wait for input indefinitely.

        Returns:
            The Optional[Int64] result of `deadline`.
        """
        if self._pending:
            return self._due
        return None

    def dispatch(mut self, now: Int64) -> Optional[Int64]:
        """Dispatch for QuietInventory.

        Args:
            now: Now (Int64).

        Returns:
            The Optional[Int64] result of `dispatch`.
        """
        if self._pending and now >= self._due:
            return self._pending.take()
        return None

    def stop(mut self):
        """Stop for QuietInventory."""
        self._pending = None
        self._stopped = True
