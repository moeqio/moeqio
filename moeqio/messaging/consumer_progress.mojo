"""Pure ACK decisions for one sequential consumer of ordered positive IDs."""


@fieldwise_init
struct AckDecision(Equatable, ImplicitlyCopyable):
    """Ack decision with _code."""

    var _code: Int
    comptime advance = Self(0)
    """Advance for AckDecision."""
    comptime repeat = Self(1)
    """Repeat for AckDecision."""
    comptime reject = Self(2)
    """Reject for AckDecision."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self._code == other._code


def decide_ack(
    floor: Int64, next_id: Optional[Int64], requested: Int64
) -> AckDecision:
    """Use one snapshot: floor (0 if new) and first remaining ID, if any.

    Contiguity is in entry order, not arithmetic: IDs may be sparse.
    Invalid snapshots and nonpositive requests fail closed.

    Args:
        floor: Floor (Int64).
        next_id: Next id (Optional[Int64]).
        requested: Requested (Int64).

    Returns:
        The AckDecision result of `decide_ack`.
    """
    if floor < 0 or requested <= 0:
        return AckDecision.reject
    if next_id and next_id.value() <= floor:
        return AckDecision.reject
    if requested == floor:
        return AckDecision.repeat
    if next_id and requested == next_id.value():
        return AckDecision.advance
    return AckDecision.reject
