"""Offline cumulative histogram bucket samples, not a full exposition."""
from .histogram import Histogram, LatencyAggregate


def histogram_bucket_text(name: String, histogram: Histogram) raises -> String:
    """Encode a legacy Prometheus metric base name and all buckets in order."""
    var chars = name.as_bytes()
    if len(chars) == 0:
        raise Error("missing histogram metric name")
    for i in range(len(chars)):
        var c = Int(chars[i])
        if not (
            65 <= c <= 90
            or 97 <= c <= 122
            or c == 95
            or c == 58
            or (i > 0 and 48 <= c <= 57)
        ):
            raise Error("invalid histogram metric name")

    var prefix = name + '_bucket{le="'
    var text = String()
    var last = histogram.finite_bucket_count()
    for i in range(last + 1):
        var le = String("+Inf") if i == last else String(
            histogram.upper_bound(i)
        )
        text += (
            prefix + le + '"} ' + String(histogram.cumulative_count(i)) + "\n"
        )
    return text^


def latency_sample_text(
    name: String, latency: LatencyAggregate
) raises -> String:
    var buckets = histogram_bucket_text(name, latency._hist)
    var count = latency._hist.cumulative_count(
        latency._hist.finite_bucket_count()
    )
    return (
        buckets
        + name
        + "_count "
        + String(count)
        + "\n"
        + name
        + "_sum "
        + String(latency._sum)
        + "\n"
    )
