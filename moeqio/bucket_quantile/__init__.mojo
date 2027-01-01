"""Classic histogram interpolation for nonnegative latency in milliseconds."""


def bucket_quantile(
    q: Float64,
    count10: UInt64,
    count50: UInt64,
    count100: UInt64,
    total: UInt64,
) raises -> Optional[Float64]:
    """Bucket quantile for bucket quantile.

    Args:
        q: Q (Float64).
        count10: Count10 (UInt64).
        count50: Count50 (UInt64).
        count100: Count100 (UInt64).
        total: Total (UInt64).

    Returns:
        The Optional[Float64] result of `bucket_quantile`.

    Raises:
        Reported failures include: q must be in [0, 1]; decreasing cumulative counts.
    """
    if not (q >= 0 and q <= 1):
        raise Error("q must be in [0, 1]")
    if count10 > count50 or count50 > count100 or count100 > total:
        raise Error("decreasing cumulative counts")
    if total == 0:
        return None
    var rank = q * Float64(total)
    if rank == 0:
        return Float64(0)
    if rank <= Float64(count10):
        return 10 * (rank / Float64(count10))
    if rank <= Float64(count50):
        return 10 + 40 * (
            (rank - Float64(count10)) / Float64(count50 - count10)
        )
    if rank <= Float64(count100):
        return 50 + 50 * (
            (rank - Float64(count50)) / Float64(count100 - count50)
        )
    return Float64(100)
