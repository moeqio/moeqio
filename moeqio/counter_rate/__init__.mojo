"""Counter rate: rate_report."""

from moeqio.observe.local import CounterSnapshot


def rate_report(
    before: CounterSnapshot,
    after: CounterSnapshot,
    start_tick: UInt64,
    end_tick: UInt64,
) raises -> String:
    """Return exact (unreduced) counts per tick for two samples of one family.

    Args:
        before: Before (CounterSnapshot).
        after: After (CounterSnapshot).
        start_tick: Start tick (UInt64).
        end_tick: End tick (UInt64).

    Returns:
        The String result of `rate_report`.

    Raises:
        Reported failures include: elapsed time must be positive; different counter schema; counter decreased.
    """
    if end_tick <= start_tick:
        raise Error("elapsed time must be positive")
    if (
        before.name != after.name
        or before.label != after.label
        or len(before.series) != len(after.series)
    ):
        raise Error("different counter schema")
    var elapsed = end_tick - start_tick
    var report = String()
    for i in range(len(before.series)):
        ref a = before.series[i]
        ref b = after.series[i]
        if a.key != b.key:
            raise Error("different counter schema")
        if b.count < a.count:
            raise Error("counter decreased")
        report += (
            before.name
            + " "
            + before.label
            + "="
            + a.key
            + " "
            + String(b.count - a.count)
            + "/"
            + String(elapsed)
            + "\n"
        )
    return report^
