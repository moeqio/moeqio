"""Log context: LogContext."""

from moeqio.observe.structured_log import LogFields


struct LogContext(Movable):
    """Owned fields; fork snapshots the formatted values, never the source spans.
    """

    var _fields: LogFields

    def __init__(out self):
        """Initialize LogContext using the supplied configuration."""
        self._fields = LogFields()

    def add(
        mut self,
        var path: String,
        data: Span[UInt8, _],
        *,
        public: Bool = False,
    ) raises:
        """Add for LogContext.

        Args:
            path: Path to use transferred to the callee.
            data: Data (Span[UInt8, _]).
            public: Public (Bool). Defaults to False.

        Raises:
            Propagates errors from the underlying log context operations.
        """
        self._fields.add(path^, data, public=public)

    def fork(self) -> Self:
        """Fork for LogContext.

        Returns:
            The Self result of `fork`.
        """
        # The floor is move-only. Clone its paired, already-redacted columns
        # together rather than retaining raw inputs or parsing emitted JSON.
        var child = Self()
        child._fields._paths = self._fields._paths.copy()
        child._fields._quoted = self._fields._quoted.copy()
        return child^

    def line(self, level: String, minimum: String) raises -> String:
        """Line for LogContext.

        Args:
            level: Level (String).
            minimum: Minimum (String).

        Returns:
            The String result of `line`.

        Raises:
            Propagates errors from the underlying log context operations.
        """
        return self._fields.line(level, minimum)
