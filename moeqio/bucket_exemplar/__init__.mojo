"""Single-owner histogram for nonnegative integer millisecond observations."""
from moeqio.observe.histogram import Histogram


struct LatencyHistogram(Movable):
    """Latency histogram with _hist, _sum, _suffixes."""

    var _hist: Histogram
    var _sum: UInt64
    # Empty suffix means no exemplar yet; slots are not cumulative.
    var _suffixes: List[String]

    def __init__(out self, bounds: List[Int]) raises:
        """Initialize LatencyHistogram using the supplied configuration.

        Args:
            bounds: Bounds (List[Int]).

        Raises:
            Propagates errors from the underlying bucket exemplar operations.
        """
        self._hist = Histogram(bounds)
        self._sum = 0
        self._suffixes = List[String](length=len(bounds) + 1, fill=String())

    def observe(mut self, value: Int) raises:
        """Observe for LatencyHistogram.

        Args:
            value: Value (Int).

        Raises:
            Reported failures include: invalid latency or histogram sum overflow.
        """
        if value < 0 or UInt64(value) > UInt64.max - self._sum:
            raise Error("invalid latency or histogram sum overflow")
        self._hist.observe(value)
        self._sum += UInt64(value)

    def observe_traced(
        mut self, value: Int, trace_id: String, unix_seconds: Int
    ) raises:
        """Record a 32-digit lowercase hex trace ID and explicit timestamp.

        Args:
            value: Value (Int).
            trace_id: Trace id (String).
            unix_seconds: Unix seconds (Int).

        Raises:
            Reported failures include: expected 32 lowercase hexadecimal digits; invalid trace ID.
        """
        var digits = trace_id.as_bytes()
        if len(digits) != 32:
            raise Error("expected 32 lowercase hexadecimal digits")
        for digit in digits:
            if not (48 <= Int(digit) <= 57 or 97 <= Int(digit) <= 102):
                raise Error("invalid trace ID")
        self.observe(value)
        var i = 0
        while (
            i < self._hist.finite_bucket_count()
            and value > self._hist.upper_bound(i)
        ):
            i += 1
        self._suffixes[i] = (
            ' # {trace_id="'
            + trace_id
            + '"} '
            + String(value)
            + " "
            + String(unix_seconds)
        )

    def _render(self, with_exemplars: Bool) -> String:
        var result = String(
            "# HELP latency_ms Latency in milliseconds\n# TYPE latency_ms"
            " histogram\n"
        )
        var last = self._hist.finite_bucket_count()
        for i in range(last + 1):
            var le = (
                String("+Inf") if i
                == last else String(self._hist.upper_bound(i)) + ".0"
            )
            result += (
                'latency_ms_bucket{le="'
                + le
                + '"} '
                + String(self._hist.cumulative_count(i))
            )
            if with_exemplars:
                result += self._suffixes[i]
            result += "\n"
        result += (
            "latency_ms_count "
            + String(self._hist.cumulative_count(last))
            + "\n"
        )
        result += "latency_ms_sum " + String(self._sum) + "\n"
        if with_exemplars:
            result += "# EOF\n"
        return result^

    def openmetrics(self) -> String:
        """Openmetrics for LatencyHistogram.

        Returns:
            The String result of `openmetrics`.
        """
        return self._render(True)

    def text(self) -> String:
        """Text for LatencyHistogram.

        Returns:
            The String result of `text`.
        """
        return self._render(False)
