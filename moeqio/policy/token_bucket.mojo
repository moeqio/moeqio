"""Token bucket: TokenBucket."""


struct TokenBucket(Movable):
    """Single-owner admission budget: one token per period of caller time."""

    var _capacity: UInt64
    var _period: UInt64
    var _tokens: UInt64
    var _anchor: UInt64
    var _last: UInt64

    def __init__(
        out self, capacity: UInt64, period: UInt64, start: UInt64
    ) raises:
        """Initialize TokenBucket using the supplied configuration.

        Args:
            capacity: Maximum number of slots.
            period: Period (UInt64).
            start: Start (UInt64).

        Raises:
            Reported failures include: capacity and period must be positive.
        """
        if capacity == 0 or period == 0:
            raise Error("capacity and period must be positive")
        self._capacity = capacity
        self._period = period
        self._tokens = capacity
        self._anchor = start
        self._last = start

    def forecast(self, now: UInt64, cost: UInt64) -> Optional[UInt64]:
        """Earliest eligible tick absent intervening takes; never advances time.

        None means rollback, invalid cost, or no representable eligible tick.

        Args:
            now: Now (UInt64).
            cost: Cost (UInt64).

        Returns:
            The Optional[UInt64] result of `forecast`.
        """
        if now < self._last or cost == 0 or cost > self._capacity:
            return None
        if cost <= self._tokens:
            return now
        # Each missing token matures one period after the preceding one.
        # Because cost fits capacity, saturation cannot delay this crossing.
        var missing = cost - self._tokens
        var limit: UInt64 = 0xFFFFFFFFFFFFFFFF
        if missing > (limit - self._anchor) // self._period:
            return None
        return max(now, self._anchor + missing * self._period)

    def try_take(mut self, now: UInt64, cost: UInt64) -> Bool:
        """Reject rollback and invalid costs without mutating the bucket.

        Args:
            now: Now (UInt64).
            cost: Cost (UInt64).

        Returns:
            The Bool result of `try_take`.
        """
        if now < self._last or cost == 0 or cost > self._capacity:
            return False
        self._last = now
        var elapsed = now - self._anchor
        var gained = elapsed // self._period
        if gained >= self._capacity - self._tokens:
            # Time spent full cannot be banked for a later burst.
            self._tokens = self._capacity
            self._anchor = now
        else:
            self._tokens += gained
            # Keep the partial token without adding timestamps or multiplying.
            self._anchor = now - elapsed % self._period
        if cost > self._tokens:
            return False
        self._tokens -= cost
        return True
