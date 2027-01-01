"""Synchronous, caller-owned sinks for named operation outcomes (no payloads)."""


trait OutcomeSink:
    """Outcome sink for outcome sink."""

    def record(mut self, operation: StringLiteral, accepted: Bool):
        """Record for outcome sink.

        Args:
            operation: Operation (StringLiteral).
            accepted: Accepted (Bool).
        """
        ...


struct NoopSink(OutcomeSink):
    """Noop sink for outcome sink."""

    def __init__(out self):
        """Initialize NoopSink using the supplied configuration."""
        pass

    def record(mut self, operation: StringLiteral, accepted: Bool):
        """Record for NoopSink.

        Args:
            operation: Operation (StringLiteral).
            accepted: Accepted (Bool).
        """
        pass


struct RecordingSink(OutcomeSink):
    """Retain the first outcome and count subsequent events without growing."""

    var first: Optional[Tuple[String, Bool]]
    """First for RecordingSink."""
    var dropped: UInt64
    """Dropped for RecordingSink."""

    def __init__(out self):
        """Initialize RecordingSink using the supplied configuration."""
        self.first = None
        self.dropped = 0

    def record(mut self, operation: StringLiteral, accepted: Bool):
        """Record for RecordingSink.

        Args:
            operation: Operation (StringLiteral).
            accepted: Accepted (Bool).
        """
        if not self.first:
            self.first = (String(operation), accepted)
        elif self.dropped != UInt64.max:
            self.dropped += 1
