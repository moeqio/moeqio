"""Exact inclusive objectives on cumulative latency counts."""


def evaluate(
    successes: UInt64, total: UInt64, numerator: UInt64, denominator: UInt64
) raises -> String:
    """Compare successes/total to a target in [0, 1]; empty is no-data.

    Args:
        successes: Successes (UInt64).
        total: Total (UInt64).
        numerator: Numerator (UInt64).
        denominator: Denominator (UInt64).

    Returns:
        The String result of `evaluate`.

    Raises:
        Reported failures include: invalid objective fraction; successes exceed total.
    """
    if denominator == 0 or numerator > denominator:
        raise Error("invalid objective fraction")
    if successes > total:
        raise Error("successes exceed total")
    if total == 0:
        return "no-data"
    # Each product of two UInt64 values fits in UInt128.
    if UInt128(successes) * UInt128(denominator) >= UInt128(total) * UInt128(
        numerator
    ):
        return "met"
    return "missed"
