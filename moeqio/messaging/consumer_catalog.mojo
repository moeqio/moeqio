"""Exact selection among a bounded set of preprovisioned consumer targets."""


@fieldwise_init
struct _Entry[T: Copyable & Deinitable](Movable):
    var name: String
    var target: Self.T


struct ConsumerCatalog[T: Copyable & Deinitable & Equatable, capacity: Int](
    Movable
):
    """Append-only, one-to-one bindings. Target equality defines identity.

    Parameters:
        T: Element type.
        capacity: Maximum number of slots.
    """

    var _entries: List[_Entry[Self.T]]

    def __init__(out self):
        """Initialize ConsumerCatalog using the supplied configuration."""
        comptime assert Self.capacity >= 0, "capacity cannot be negative"
        self._entries = List[_Entry[Self.T]]()

    def register(mut self, var name: String, var target: Self.T) raises:
        """Reject invalid bindings without changing existing selections.

        Args:
            name: Name (String) transferred to the callee.
            target: Target (Self.T) transferred to the callee.

        Raises:
            Reported failures include: empty consumer name; consumer catalog full; duplicate consumer name; consumer target already bound.
        """
        if not name:
            raise Error("empty consumer name")
        if len(self._entries) == Self.capacity:
            raise Error("consumer catalog full")
        for i in range(len(self._entries)):
            ref entry = self._entries[i]
            if entry.name == name:
                raise Error("duplicate consumer name")
            if entry.target == target:
                raise Error("consumer target already bound")
        self._entries.append(_Entry[Self.T](name^, target^))

    def select(self, name: String) -> Optional[Self.T]:
        """Return only registered targets; never derive a target from input.

        Args:
            name: Name (String).

        Returns:
            The Optional[Self.T] result of `select`.
        """
        for i in range(len(self._entries)):
            ref entry = self._entries[i]
            if entry.name == name:
                return entry.target.copy()
        return None
