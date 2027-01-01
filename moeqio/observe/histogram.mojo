"""Single-owner, fixed-schema histogram of signed integer samples."""

comptime MAX_BOUNDARIES = 64
"""Max boundaries for histogram."""


struct Histogram(Movable):
    """Histogram with _bounds, _counts."""

    var _bounds: List[Int]
    var _counts: List[UInt64]

    def __init__(out self, boundaries: List[Int]) raises:
        """Declare 1..64 strictly increasing inclusive upper bounds.

        Args:
            boundaries: Boundaries (List[Int]).

        Raises:
            Reported failures include: invalid histogram boundary count; histogram boundaries must strictly increase.
        """
        if not 1 <= len(boundaries) <= MAX_BOUNDARIES:
            raise Error("invalid histogram boundary count")
        for i in range(1, len(boundaries)):
            if boundaries[i] <= boundaries[i - 1]:
                raise Error("histogram boundaries must strictly increase")
        self._bounds = boundaries.copy()
        self._counts = List[UInt64](length=len(boundaries) + 1, fill=0)

    def observe(mut self, value: Int, amount: UInt64 = 1) raises:
        """Record amount occurrences. Reject count overflow before any update.

        Args:
            value: Value (Int).
            amount: Amount (UInt64). Defaults to 1.

        Raises:
            Reported failures include: histogram count overflow.
        """
        var last = len(self._bounds)
        # +Inf includes every sample, so this check protects every bucket.
        if amount > UInt64.max - self._counts[last]:
            raise Error("histogram count overflow")
        for i in range(last):
            if value <= self._bounds[i]:
                self._counts[i] += amount
        self._counts[last] += amount

    def merge(mut self, other: Histogram) raises:
        """Add a worker's cumulative counts; reject without partial updates.

        Args:
            other: Value to compare against.

        Raises:
            Reported failures include: incompatible histogram bounds; histogram count overflow.
        """
        if self._bounds != other._bounds:
            raise Error("incompatible histogram bounds")
        var last = len(self._bounds)
        # +Inf dominates every finite count in both histograms.
        if other._counts[last] > UInt64.max - self._counts[last]:
            raise Error("histogram count overflow")
        for i in range(last + 1):
            self._counts[i] += other._counts[i]

    def finite_bucket_count(self) -> Int:
        """Finite bucket count for Histogram.

        Returns:
            The Int result of `finite_bucket_count`.
        """
        return len(self._bounds)

    def upper_bound(self, i: Int) -> Int:
        """Inclusive upper bound for 0 <= i < finite_bucket_count().

        Args:
            i: I (Int).

        Returns:
            The Int result of `upper_bound`.
        """
        return self._bounds[i]

    def cumulative_count(self, i: Int) -> UInt64:
        """Count at index i; finite_bucket_count() denotes +Inf.

        Args:
            i: I (Int).

        Returns:
            The UInt64 result of `cumulative_count`.
        """
        return self._counts[i]

    def snapshot(self) -> String:
        """Owned local text in boundary order, including zeros and final total.

        Returns:
            The String result of `snapshot`.
        """
        var text = String()
        for i in range(len(self._bounds)):
            text += (
                "le="
                + String(self._bounds[i])
                + " "
                + String(self._counts[i])
                + "\n"
            )
        return (
            text + "le=+Inf " + String(self._counts[len(self._bounds)]) + "\n"
        )


struct LatencyAggregate(Movable):
    """Single-owner nonnegative samples; merge worker state, not bucket text."""

    var _hist: Histogram
    var _sum: UInt64

    def __init__(out self, bounds: List[Int]) raises:
        """Initialize LatencyAggregate using the supplied configuration.

        Args:
            bounds: Bounds (List[Int]).

        Raises:
            Propagates errors from the underlying histogram operations.
        """
        self._hist = Histogram(bounds)
        self._sum = 0

    def observe(mut self, value: Int) raises:
        """Observe for LatencyAggregate.

        Args:
            value: Value (Int).

        Raises:
            Reported failures include: negative latency; latency sum overflow.
        """
        if value < 0:
            raise Error("negative latency")
        if UInt64(value) > UInt64.max - self._sum:
            raise Error("latency sum overflow")
        self._hist.observe(value)
        self._sum += UInt64(value)

    def merge(mut self, other: LatencyAggregate) raises:
        """Merge for LatencyAggregate.

        Args:
            other: Value to compare against.

        Raises:
            Reported failures include: latency sum overflow.
        """
        if other._sum > UInt64.max - self._sum:
            raise Error("latency sum overflow")
        self._hist.merge(other._hist)
        self._sum += other._sum

    def snapshot(self) -> String:
        """Snapshot for LatencyAggregate.

        Returns:
            The String result of `snapshot`.
        """
        var count = self._hist.cumulative_count(
            self._hist.finite_bucket_count()
        )
        return (
            self._hist.snapshot()
            + "count "
            + String(count)
            + "\nsum "
            + String(self._sum)
            + "\n"
        )
