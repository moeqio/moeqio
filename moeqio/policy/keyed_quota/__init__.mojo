"""Keyed quota: ClassBudget, KeyedQuota."""

from moeqio.policy.token_bucket import TokenBucket


@fieldwise_init
struct ClassBudget(ImplicitlyCopyable):
    """Class budget with class_id, capacity, period."""

    var class_id: UInt8
    """Class id for ClassBudget."""
    var capacity: UInt64
    """Capacity for ClassBudget."""
    var period: UInt64
    """Period for ClassBudget."""


@fieldwise_init
struct _Entry(Movable):
    var class_id: UInt8
    var bucket: TokenBucket


struct KeyedQuota(Movable):
    """Fixed at construction: at most 256 workload classes, no default bucket.
    """

    var _entries: List[_Entry]

    def __init__(out self, classes: List[ClassBudget], start: UInt64) raises:
        """Initialize KeyedQuota using the supplied configuration.

        Args:
            classes: Classes (List[ClassBudget]).
            start: Start (UInt64).

        Raises:
            Reported failures include: too many workload classes; duplicate workload class.
        """
        self._entries = List[_Entry]()
        if len(classes) > 256:
            raise Error("too many workload classes")
        for config in classes:
            for i in range(len(self._entries)):
                if self._entries[i].class_id == config.class_id:
                    raise Error("duplicate workload class")
            self._entries.append(
                _Entry(
                    config.class_id,
                    TokenBucket(config.capacity, config.period, start),
                )
            )

    def try_take(
        mut self, class_id: UInt8, now: UInt64, cost: UInt64 = 1
    ) -> Bool:
        """Try take for KeyedQuota.

        Args:
            class_id: Class id (UInt8).
            now: Now (UInt64).
            cost: Cost (UInt64). Defaults to 1.

        Returns:
            The Bool result of `try_take`.
        """
        for i in range(len(self._entries)):
            if self._entries[i].class_id == class_id:
                return self._entries[i].bucket.try_take(now, cost)
        return False
