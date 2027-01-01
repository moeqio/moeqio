"""Bounded registry of independently polled schedules, in insertion order."""
from moeqio.policy.scheduler import Schedule, TickDecision


@fieldwise_init
struct NamedDeadline(Movable):
    """Named deadline with key, tick."""

    var key: String
    """Key for NamedDeadline."""
    var tick: UInt64
    """Tick for NamedDeadline."""


@fieldwise_init
struct _Entry(Movable):
    var key: String
    var schedule: Schedule


struct ScheduleSet:
    """Schedule set with _capacity, _entries."""

    var _capacity: Int
    var _entries: List[_Entry]

    def __init__(out self, capacity: Int) raises:
        """Initialize ScheduleSet using the supplied configuration.

        Args:
            capacity: Maximum number of slots.

        Raises:
            Reported failures include: schedule capacity must be positive.
        """
        if capacity <= 0:
            raise Error("schedule capacity must be positive")
        self._capacity = capacity
        self._entries = List[_Entry]()

    def _index(self, key: String) -> Int:
        for i in range(len(self._entries)):
            if self._entries[i].key == key:
                return i
        return -1

    def register(mut self, var key: String, var schedule: Schedule) raises:
        """Register a method and path pattern under the supplied route ID.

        Args:
            key: Lookup key transferred to the callee.
            schedule: Schedule (Schedule) transferred to the callee.

        Raises:
            Reported failures include: duplicate schedule key; schedule table full.
        """
        if self._index(key) >= 0:
            raise Error("duplicate schedule key")
        if len(self._entries) == self._capacity:
            raise Error("schedule table full")
        self._entries.append(_Entry(key^, schedule^))

    def remove(mut self, key: String) -> Bool:
        """Remove for ScheduleSet.

        Args:
            key: Lookup key.

        Returns:
            The Bool result of `remove`.
        """
        var i = self._index(key)
        if i < 0:
            return False
        _ = self._entries.pop(i)
        return True

    def next_due(self) -> Optional[NamedDeadline]:
        """Next due for ScheduleSet.

        Returns:
            The Optional[NamedDeadline] result of `next_due`.
        """
        var best = -1
        var tick: UInt64 = 0
        for i in range(len(self._entries)):
            var due = self._entries[i].schedule.next_due()
            if due and (best < 0 or due.value() < tick):
                best = i
                tick = due.value()
        if best < 0:
            return None
        return NamedDeadline(self._entries[best].key.copy(), tick)

    def poll(
        mut self, key: String, now: UInt64, *, busy: Bool
    ) raises -> TickDecision:
        """Poll for ScheduleSet.

        Args:
            key: Lookup key.
            now: Now (UInt64).
            busy: Busy (Bool).

        Returns:
            The TickDecision result of `poll`.

        Raises:
            Reported failures include: unknown schedule key.
        """
        var i = self._index(key)
        if i < 0:
            raise Error("unknown schedule key")
        return self._entries[i].schedule.poll(now, busy=busy)
