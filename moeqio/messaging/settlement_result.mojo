"""Caller evidence for one consumer settlement, not a decision to send an ACK."""


@fieldwise_init
struct SettlementResult(Equatable, ImplicitlyCopyable):
    """Confirmed requires a matching positive reply; rejected requires a known
    refusal (including validation before send). Missing or ambiguous evidence
    is unknown even if an independent observer later sees the effect.
    No outcome directs the caller to replay.
    """

    var _code: UInt8
    comptime unknown = Self(0)
    """Unknown for SettlementResult."""
    comptime confirmed = Self(1)
    """Confirmed for SettlementResult."""
    comptime rejected = Self(2)
    """Rejected for SettlementResult."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self._code == other._code
