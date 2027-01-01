"""Bounded structured fields. Only the typed entry points supply JSON tokens."""
from moeqio.observe.structured_log import (
    MAX_FIELDS,
    MAX_VALUE,
    _private_path,
    _quote_bytes,
)


struct ScalarFields(Movable):
    """Scalar fields with _entries."""

    var _entries: List[Tuple[String, String]]

    def __init__(out self):
        """Initialize ScalarFields using the supplied configuration."""
        self._entries = []

    def _insert(
        mut self, var path: String, var token: String, public: Bool
    ) raises:
        if len(self._entries) >= MAX_FIELDS:
            raise Error("log field limit exceeded")
        if _private_path(path) or not public:
            token = '"[REDACTED]"'
        var pos = len(self._entries)
        for i in range(len(self._entries)):
            if self._entries[i][0] == path:
                raise Error("duplicate field")
            if self._entries[i][0] > path:
                pos = i
                break
        self._entries.insert(pos, (path^, token^))

    def add_bytes(
        mut self,
        var path: String,
        data: Span[UInt8, _],
        *,
        public: Bool = False,
    ) raises:
        """Add bytes for ScalarFields.

        Args:
            path: Path to use transferred to the callee.
            data: Data (Span[UInt8, _]).
            public: Public (Bool). Defaults to False.

        Raises:
            Reported failures include: log field limit exceeded.
        """
        if len(data) > MAX_VALUE:
            raise Error("log field limit exceeded")
        self._insert(path^, _quote_bytes(data), public)

    def add_bool(
        mut self, var path: String, value: Bool, *, public: Bool = False
    ) raises:
        """Add bool for ScalarFields.

        Args:
            path: Path to use transferred to the callee.
            value: Value (Bool).
            public: Public (Bool). Defaults to False.

        Raises:
            Propagates errors from the underlying scalar outcome operations.
        """
        self._insert(path^, "true" if value else "false", public)

    def add_count(
        mut self, var path: String, value: UInt64, *, public: Bool = False
    ) raises:
        """Add count for ScalarFields.

        Args:
            path: Path to use transferred to the callee.
            value: Value (UInt64).
            public: Public (Bool). Defaults to False.

        Raises:
            Propagates errors from the underlying scalar outcome operations.
        """
        self._insert(path^, String(value), public)

    def line(self) -> String:
        """Line for ScalarFields.

        Returns:
            The String result of `line`.
        """
        var text = String('{"level":"INFO","fields":{')
        for i in range(len(self._entries)):
            if i:
                text += ","
            text += '"' + self._entries[i][0] + '":' + self._entries[i][1]
        return text + "}}\n"
