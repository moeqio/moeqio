"""Offline final HTTP request metadata. Supply a public ID, never a body."""
from moeqio.observe.structured_log import MAX_VALUE, enabled
from moeqio.codec.json_check import check_json


def _quoted_id(value: String) -> String:
    # Unlike octet-oriented LogFields, preserve non-ASCII UTF-8 runs intact.
    var digits = String("0123456789abcdef")
    var text = String('"')
    var start = 0
    for i in range(value.byte_length()):
        var n = Int(value.as_bytes()[i])
        if n >= 32 and n != 34 and n != 92:
            continue
        text += String(value[byte=start:i])
        var hi = n // 16
        var lo = n % 16
        text += (
            "\\u00"
            + String(digits[byte = hi : hi + 1])
            + String(digits[byte = lo : lo + 1])
        )
        start = i + 1
    return text + String(value[byte=start:]) + '"'


struct RequestCompleted(Movable):
    """Owned public request ID, final status and caller-measured nanoseconds."""

    var request_id: String
    """Request id for RequestCompleted."""
    var status: Int
    """Status for RequestCompleted."""
    var elapsed_ns: Int
    """Elapsed ns for RequestCompleted."""

    def __init__(
        out self, var request_id: String, status: Int, elapsed_ns: Int
    ) raises:
        """Initialize RequestCompleted using the supplied configuration.

        Args:
            request_id: Request id (String) transferred to the callee.
            status: Status (Int).
            elapsed_ns: Elapsed ns (Int).

        Raises:
            Propagates errors from the underlying service event operations.
        """
        self.request_id = request_id^
        self.status = status
        self.elapsed_ns = elapsed_ns
        self._validate()

    def _validate(self) raises:
        if not 1 <= self.request_id.byte_length() <= MAX_VALUE:
            raise Error("invalid request ID length")
        if not 200 <= self.status <= 599:
            raise Error("expected final response status")
        if self.elapsed_ns < 0:
            raise Error("negative elapsed time")

    def error_class(self) -> String:
        """Error class for RequestCompleted.

        Returns:
            The String result of `error_class`.
        """
        if self.status >= 500:
            return "server_error"
        if self.status >= 400:
            return "client_error"
        return "none"

    def line(self, minimum: String = "INFO") raises -> String:
        """Return one LF-terminated JSON object, or empty if filtered.

        Args:
            minimum: Minimum (String). Defaults to "INFO".

        Returns:
            The String result of `line`.

        Raises:
            Propagates errors from the underlying service event operations.
        """
        self._validate()
        var level = String("INFO")
        if self.status >= 500:
            level = "ERROR"
        elif self.status >= 400:
            level = "WARN"
        if not enabled(level, minimum):
            return ""
        var text = String('{"event":"request_completed","level":"') + level
        text += '","error_class":"' + self.error_class() + '"'
        text += ',"status":' + String(self.status)
        text += ',"elapsed_ns":' + String(self.elapsed_ns)
        text += ',"request_id":' + _quoted_id(self.request_id) + "}\n"
        check_json(text.as_bytes(), 6 * MAX_VALUE + 192, 1)
        return text^
