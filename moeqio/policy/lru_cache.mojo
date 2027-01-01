"""Caller-owned fixed-capacity LRU for String keys. No synchronization."""


@fieldwise_init
struct CacheEntry[V: Movable & Deinitable](Movable):
    """Cache entry with key, value.

    Parameters:
        V: V (Movable & Deinitable).
    """

    var key: String
    """Key for CacheEntry."""
    var value: Self.V
    """Value for CacheEntry."""


struct LruCache[V: Movable & Deinitable](Movable, Sized):
    """Lru cache with _entries, _capacity.

    Parameters:
        V: V (Movable & Deinitable).
    """

    # LRU first, MRU last. Linear search keeps the ownership graph flat.
    var _entries: List[CacheEntry[Self.V]]
    var _capacity: Int

    def __init__(out self, *, capacity: Int) raises:
        """Initialize LruCache using the supplied configuration.

        Args:
            capacity: Maximum number of slots.

        Raises:
            Reported failures include: cache capacity must be positive.
        """
        if capacity <= 0:
            raise Error("cache capacity must be positive")
        self._capacity = capacity
        self._entries = List[CacheEntry[Self.V]](capacity=capacity)

    def __len__(self) -> Int:
        """Return the current number of elements.

        Returns:
            The Int result of `__len__`.
        """
        return len(self._entries)

    def _index(self, key: String) -> Int:
        for i in range(len(self)):
            if self._entries[i].key == key:
                return i
        return -1

    def peek(self, key: String) raises -> ref[self._entries[0].value] Self.V:
        """Borrow a value without changing recency. Raise on a miss.

        Args:
            key: Lookup key.

        Returns:
            The ref[self._entries[0].value] Self.V result of `peek`.

        Raises:
            Reported failures include: cache miss.
        """
        var i = self._index(key)
        if i < 0:
            raise Error("cache miss")
        return self._entries[i].value

    def get(mut self, key: String) raises -> ref[self._entries[0].value] Self.V:
        """Borrow a value and mark it most recently used. Raise on a miss.

        Args:
            key: Lookup key.

        Returns:
            The ref[self._entries[0].value] Self.V result of `get`.

        Raises:
            Reported failures include: cache miss.
        """
        var i = self._index(key)
        if i < 0:
            raise Error("cache miss")
        if i != len(self) - 1:
            var hit = self._entries.pop(i)
            self._entries.append(hit^)
        return self._entries[len(self) - 1].value

    def put(
        mut self, var key: String, var value: Self.V
    ) -> Optional[CacheEntry[Self.V]]:
        """Install as MRU. Transfer any replaced or evicted entry to the caller.

        Args:
            key: Lookup key transferred to the callee.
            value: Value (Self.V) transferred to the callee.

        Returns:
            The Optional[CacheEntry[Self.V]] result of `put`.
        """
        var i = self._index(key)
        var displaced = Optional[CacheEntry[Self.V]]()
        if i >= 0:
            displaced = self._entries.pop(i)
        elif len(self) == self._capacity:
            displaced = self._entries.pop(0)
        self._entries.append(CacheEntry[Self.V](key^, value^))
        return displaced^
