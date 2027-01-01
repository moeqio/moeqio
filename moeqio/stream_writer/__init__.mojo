"""Single-owner FIFO for a producer and a synchronous sink adapter."""


struct StreamWriter(Movable):
    """Bound admission by unconsumed bytes and outstanding chunks."""

    var _slots: List[List[UInt8]]
    var _closed: Bool
    var _cancelled: Bool
    var _limit: Int
    var _head: Int
    var _offset: Int
    var _count: Int
    var _pending: Int

    def __init__(out self, max_chunks: Int, max_bytes: Int) raises:
        """Allocate an empty FIFO.

        Args:
            max_chunks: Number of outstanding slots.
            max_bytes: Total unsent byte limit.

        Raises:
            Either limit is nonpositive.
        """
        if max_chunks <= 0 or max_bytes <= 0:
            raise Error("invalid limits")
        self._slots = List[List[UInt8]](length=max_chunks, fill=List[UInt8]())
        self._closed = False
        self._cancelled = False
        self._limit = max_bytes
        self._head = 0
        self._offset = 0
        self._count = 0
        self._pending = 0

    def offer(mut self, data: Span[UInt8, ...]) raises -> Bool:
        """Copy all bytes on acceptance.

        Args:
            data: Borrowed nonempty span fitting the byte limit.

        Returns:
            False under pressure; retry the entire input after draining.

        Raises:
            Invalid size, finished or cancelled writer.
        """
        if self._cancelled:
            raise Error("cancelled")
        if self._closed:
            raise Error("finished")
        var n = len(data)
        if n == 0:
            raise Error("empty chunk")
        if n > self._limit:
            raise Error("chunk over limit")
        if self._count == len(self._slots) or n > self._limit - self._pending:
            return False
        var chunk = List[UInt8](capacity=n)
        for i in range(n):
            chunk.append(data[i])
        self._slots[(self._head + self._count) % len(self._slots)] = chunk^
        self._count += 1
        self._pending += n
        return True

    def peek(self) -> Span[UInt8, origin_of(self._slots[0][0])]:
        """Borrow without consuming.

        Returns:
            Unsent head suffix, empty when idle.
        """
        return Span(self._slots[self._head])[self._offset:]

    def consume(mut self, n: Int) raises:
        """Commit a sink write.

        Args:
            n: Number of bytes accepted locally.

        Raises:
            Count nonpositive or beyond the current peek.
        """
        if n <= 0 or n > len(self.peek()):
            raise Error("invalid consume")
        self._pending -= n
        self._offset += n
        if self._offset == len(self._slots[self._head]):
            self._slots[self._head] = List[UInt8]()
            self._head = (self._head + 1) % len(self._slots)
            self._offset = 0
            self._count -= 1

    def flush(self) -> Bool:
        """Poll without I/O.

        Returns:
            True when empty and not cancelled.
        """
        return not self._cancelled and self._pending == 0

    def finish(mut self) raises:
        """Seal admission, retaining pending data for drain.

        Raises:
            Already cancelled.
        """
        if self._cancelled:
            raise Error("cancelled")
        self._closed = True

    def finished(self) -> Bool:
        """Check local completion.

        Returns:
            True only after finish and successful local drain.
        """
        return self._closed and self.flush()

    def cancelled(self) -> Bool:
        """Check abort state.

        Returns:
            True only after abort, never after successful finish.
        """
        return self._cancelled

    def cancel(mut self) -> Int:
        """Abort once.

        Returns:
            Unconsumed bytes discarded, zero on repeated calls.
        """
        if self._cancelled or self.finished():
            return 0
        var discarded = self._pending
        self._cancelled = True
        while self._count > 0:
            self._slots[self._head] = List[UInt8]()
            self._head = (self._head + 1) % len(self._slots)
            self._count -= 1
        self._pending = 0
        self._offset = 0
        return discarded
