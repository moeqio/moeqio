"""Decoder for the first PORT line on a dedicated startup stream."""


struct ReadinessParser(Movable):
    """Readiness parser with _count, _value, _complete, _failed."""

    var _count: Int
    var _value: Int
    var _complete: Bool
    var _failed: Bool

    def __init__(out self):
        """Initialize ReadinessParser using the supplied configuration."""
        self._count = 0
        self._value = 0
        self._complete = False
        self._failed = False

    def port(self) -> Int:
        """Return zero until a complete valid announcement has arrived.

        Returns:
            The Int result of `port`.
        """
        return self._value if self._complete else 0

    def _reject(mut self) raises:
        self._failed = True
        raise Error("invalid readiness announcement")

    def feed(mut self, chunk: Span[UInt8, _]) raises -> Int:
        """Consume through LF, returning the count used from this chunk.

        Args:
            chunk: Chunk (Span[UInt8, _]).

        Returns:
            The Int result of `feed`.

        Raises:
            Propagates errors from the underlying readiness operations.
        """
        if self._failed:
            self._reject()
        if self._complete:
            return 0
        comptime PREFIX = "PORT "
        for i in range(len(chunk)):
            var b = Int(chunk[i])
            if self._count < 5:
                if b != Int(PREFIX.as_bytes()[self._count]):
                    self._reject()
            elif b == 10:
                if self._value == 0:
                    self._reject()
                self._complete = True
                return i + 1
            else:
                if (
                    b < 48
                    or b > 57
                    or (self._count == 5 and b == 48)
                    or self._count >= 10
                ):
                    self._reject()
                self._value = self._value * 10 + b - 48
                if self._value > 65535:
                    self._reject()
            self._count += 1
        return len(chunk)

    def finish(mut self) raises -> Int:
        """Finish for ReadinessParser.

        Returns:
            The value of `self._value`.

        Raises:
            Propagates errors from the underlying readiness operations.
        """
        if not self._complete:
            self._reject()
        return self._value
