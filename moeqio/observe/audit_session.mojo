"""Audit session: AuditProcessor, AuditSession."""


trait AuditProcessor(Deinitable, Movable):
    """Accept audit records and flush them under a bounded deadline."""

    def record(mut self, body: String):
        """Record for audit session.

        Args:
            body: Body (String).
        """
        ...

    def flush(mut self, timeout_ms: Int) -> Bool:
        """Flush for audit session.

        Args:
            timeout_ms: Timeout in milliseconds.

        Returns:
            The Bool result of `flush`.
        """
        ...

    def shutdown(mut self):
        """Shutdown for audit session."""
        ...


struct AuditSession[P: AuditProcessor](Movable):
    """Audit session with _processor, _closed.

    Parameters:
        P: P (AuditProcessor).
    """

    var _processor: Self.P
    var _closed: Bool

    def __init__(out self, var processor: Self.P):
        """Initialize AuditSession using the supplied configuration.

        Args:
            processor: Processor (Self.P) transferred to the callee.
        """
        self._processor = processor^
        self._closed = False

    def record(mut self, body: String) -> Bool:
        """Record for AuditSession.

        Args:
            body: Body (String).

        Returns:
            The Bool result of `record`.
        """
        if self._closed:
            return False
        self._processor.record(body)
        return True

    def flush(mut self, timeout_ms: Int) -> Bool:
        """Flush for AuditSession.

        Args:
            timeout_ms: Timeout in milliseconds.

        Returns:
            The Bool result of `flush`.
        """
        if self._closed or timeout_ms <= 0:
            return False
        return self._processor.flush(timeout_ms)

    def shutdown(mut self):
        """Shutdown for AuditSession."""
        if not self._closed:
            self._closed = True
            self._processor.shutdown()
