"""Bounded, single-record formatter. Dotted paths are explicit context."""

comptime MAX_FIELDS = 32
"""Max fields for structured log."""
comptime MAX_PATH = 64
"""Max path for structured log."""
comptime MAX_VALUE = 256
"""Max value for structured log."""


def _rank(level: String) raises -> Int:
    if level == "DEBUG":
        return 0
    if level == "INFO":
        return 1
    if level == "WARN":
        return 2
    if level == "ERROR":
        return 3
    raise Error("invalid log level")


def enabled(level: String, minimum: String) raises -> Bool:
    """Check both levels before constructing an expensive record.

    Args:
        level: Level (String).
        minimum: Minimum (String).

    Returns:
        The Bool result of `enabled`.

    Raises:
        Propagates errors from the underlying structured log operations.
    """
    return _rank(level) >= _rank(minimum)


def _sensitive(part: String) -> Bool:
    var k = part.lower().replace("-", "").replace("_", "")
    return (
        "password" in k
        or "passwd" in k
        or "secret" in k
        or "token" in k
        or "authorization" in k
        or "cookie" in k
        or "apikey" in k
        or "credential" in k
        or "privatekey" in k
    )


def _private_path(path: String) raises -> Bool:
    if not 1 <= path.byte_length() <= MAX_PATH:
        raise Error("invalid field path length")
    var start = 0
    var hidden = False
    for i in range(path.byte_length() + 1):
        if i == path.byte_length() or path.as_bytes()[i] == 46:
            if i == start:
                raise Error("empty path segment")
            hidden |= _sensitive(String(path[byte=start:i]))
            start = i + 1
        else:
            var n = Int(path.as_bytes()[i])
            if not (
                65 <= n <= 90
                or 97 <= n <= 122
                or 48 <= n <= 57
                or n == 95
                or n == 45
            ):
                raise Error("invalid field name")
    return hidden


def _quote_bytes(data: Span[UInt8, _]) raises -> String:
    # Encode each octet independently; never interpret untrusted bytes as UTF-8.
    var hex = String("0123456789abcdef")
    var text = String('"')
    for i in range(len(data)):
        var n = Int(data[i])
        if n == 34:
            text += '\\"'
        elif n == 92:
            text += "\\\\"
        elif 32 <= n < 127:
            text += String(from_utf8=data[i : i + 1])
        else:
            var hi = n // 16
            var lo = n % 16
            text += (
                "\\u00"
                + String(hex[byte = hi : hi + 1])
                + String(hex[byte = lo : lo + 1])
            )
    return text + '"'


struct LogFields(Movable):
    """Log fields with _paths, _quoted."""

    var _paths: List[String]
    var _quoted: List[String]

    def __init__(out self):
        """Initialize LogFields using the supplied configuration."""
        self._paths = List[String]()
        self._quoted = List[String]()

    def add(
        mut self,
        var path: String,
        data: Span[UInt8, _],
        *,
        public: Bool = False,
    ) raises:
        """Values are private unless explicitly public; sensitive paths always win.

        Args:
            path: Path to use transferred to the callee.
            data: Data (Span[UInt8, _]).
            public: Public (Bool). Defaults to False.

        Raises:
            Reported failures include: log field limit exceeded; duplicate field.
        """
        if len(self._paths) >= MAX_FIELDS or len(data) > MAX_VALUE:
            raise Error("log field limit exceeded")
        var hidden = _private_path(path) or not public
        var pos = len(self._paths)
        for i in range(len(self._paths)):
            if self._paths[i] == path:
                raise Error("duplicate field")
            if self._paths[i] > path:
                pos = i
                break
        var quoted = String('"[REDACTED]"')
        if not hidden:
            quoted = _quote_bytes(data)
        self._paths.insert(pos, path^)
        self._quoted.insert(pos, quoted^)

    def line(self, level: String, minimum: String) raises -> String:
        """One complete LF-terminated record, or empty when filtered.

        Args:
            level: Level (String).
            minimum: Minimum (String).

        Returns:
            The String result of `line`.

        Raises:
            Propagates errors from the underlying structured log operations.
        """
        if not enabled(level, minimum):
            return ""
        var out_text = String('{"level":"') + level + '","fields":{'
        for i in range(len(self._paths)):
            if i:
                out_text += ","
            out_text += '"' + self._paths[i] + '":' + self._quoted[i]
        return out_text + "}}\n"


def lazy_line[
    T: Movable, //, resolve: def(mut T) raises thin -> LogFields
](level: String, minimum: String, mut context: T) raises -> String:
    """Build fields once for an enabled record; never call resolve otherwise.

    Parameters:
        T: Element type.
        resolve: Resolve (def(mut T) raises thin -> LogFields).

    Args:
        level: Level (String).
        minimum: Minimum (String).
        context: Context (T).

    Returns:
        The String result of `lazy_line`.

    Raises:
        Propagates errors from the underlying structured log operations.
    """
    if not enabled(level, minimum):
        return ""
    return resolve(context).line(level, minimum)
