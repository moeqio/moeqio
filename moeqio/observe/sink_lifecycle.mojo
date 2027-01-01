"""Single-owner lifecycle for a synchronous local outcome sink; no I/O."""

from moeqio.observe.outcome_sink import OutcomeSink, RecordingSink


struct LocalSinkSession(OutcomeSink):
    """Retain the first event and count drops in each active interval."""

    var _active: Optional[RecordingSink]

    def __init__(out self):
        """Initialize LocalSinkSession using the supplied configuration."""
        self._active = RecordingSink()

    def record(mut self, operation: StringLiteral, accepted: Bool):
        """Record for LocalSinkSession.

        Args:
            operation: Operation (StringLiteral).
            accepted: Accepted (Bool).
        """
        if self._active:
            self._active.value().record(operation, accepted)

    def drain(mut self) -> Optional[RecordingSink]:
        """Return the active buffer (even if empty) and reset it; None if sealed.

        Returns:
            The Optional[RecordingSink] result of `drain`.
        """
        if not self._active:
            return None
        var batch = self._active.take()
        self._active = RecordingSink()
        return batch^

    def finish(mut self) -> Optional[RecordingSink]:
        """Seal and return the buffer once, even if empty. Ignore later writes.

        Returns:
            The Optional[RecordingSink] result of `finish`.
        """
        if self._active:
            return self._active.take()
        return None
