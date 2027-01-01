"""Single-owner paired outcome counts and elapsed time for one operation."""
from ._counter_sample_text import _check_identifier
from ._histogram_bucket_text import latency_sample_text
from .histogram import LatencyAggregate
from .local import CounterFamily


struct OperationMetrics(Movable):
    """Operation metrics with _outcomes, _duration."""

    var _outcomes: CounterFamily
    var _duration: LatencyAggregate

    def __init__(out self, var name: String, bounds_ns: List[Int]) raises:
        """Initialize OperationMetrics using the supplied configuration.

        Args:
            name: Name (String) transferred to the callee.
            bounds_ns: Bounds ns (List[Int]).

        Raises:
            Propagates errors from the underlying operation operations.
        """
        _check_identifier(name)
        self._outcomes = CounterFamily(
            name^, "outcome", ["accepted", "rejected"]
        )
        self._duration = LatencyAggregate(bounds_ns)

    def observe(mut self, accepted: Bool, elapsed_ns: Int) raises:
        """Observe for OperationMetrics.

        Args:
            accepted: Accepted (Bool).
            elapsed_ns: Elapsed ns (Int).

        Raises:
            Propagates errors from the underlying operation operations.
        """
        # Validate the duration first. A fixed outcome key cannot be unknown,
        # and neither outcome can overflow before the histogram's total count.
        self._duration.observe(elapsed_ns)
        self._outcomes.add("accepted" if accepted else "rejected")

    def text(self) raises -> String:
        """Text for OperationMetrics.

        Returns:
            The String result of `text`.

        Raises:
            Propagates errors from the underlying operation operations.
        """
        var counts = self._outcomes.owned_snapshot()
        var name = counts.name + "_total"
        var text = "# TYPE " + name + " counter\n"
        for i in range(len(counts.series)):
            ref row = counts.series[i]
            text += (
                name + '{outcome="' + row.key + '"} ' + String(row.count) + "\n"
            )
        var duration = counts.name + "_duration_nanoseconds"
        return (
            text
            + "# TYPE "
            + duration
            + " histogram\n"
            + latency_sample_text(duration, self._duration)
        )
