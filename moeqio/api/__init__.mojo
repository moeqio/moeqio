"""Opt-in HTTP bindings for RC5 App handlers."""
from moeqio.codec.json_check import check_json
from moeqio.decimal_bound import parse_decimal
from moeqio.http_wire import WireRequest
from moeqio.input_fields import (
    FieldResult,
    IntegerField,
    form_integer,
    json_integer,
)
from moeqio.router import RouteResult
from moeqio.web_service import ChunkSource, StreamReply
from moeqio.web_dispatch import WebResponse


def json_reply(status: Int, var body: String, cap: Int) raises -> WebResponse:
    """Check encoded bytes before committing effects; use the same cap as App.

    Args:
        status: HTTP status passed to the response constructor.
        body: Already encoded JSON text transferred to the response.
        cap: Maximum body size in bytes, excluding headers.

    Returns:
        A response with Content-Type set to application/json.

    Raises:
        If the body exceeds the cap, fails JSON validation (depth limit
        16), or the content type cannot be added.
    """
    if len(body.as_bytes()) > cap:
        raise Error("response body limit exceeded")
    check_json(body.as_bytes(), cap, 16)
    var response = WebResponse(status, body^)
    response.add_header("Content-Type", "application/json")
    return response^


@fieldwise_init
struct Binding(Movable):
    """Owned integer or failure. A present zero is successful."""

    var value: Optional[UInt64]
    """Absent on rejection."""
    var source: String
    """Input location: path, query or body."""
    var field: String
    """Requested name, including for malformed input."""
    var code: String
    """Empty on success; duplicate means a repeated decoded field."""

    def reject(self, cap: Int) raises -> WebResponse:
        """Render a compact client error; retain details in the binding.

        Args:
            cap: Maximum encoded error body size in bytes.

        Returns:
            A JSON error with status 415 and label media for unsupported
            media, otherwise 400 with label json for invalid JSON or the
            requested field name for other failures.

        Raises:
            If a value is present, the label contains a control byte below
            32, double quote or backslash, or json_reply fails.
        """
        if self.value:
            raise Error("cannot reject a valid binding")
        var label = self.field.copy()
        var status = 400
        if self.code == "unsupported_media":
            status = 415
            label = "media"
        elif self.code == "invalid_json":
            label = "json"
        for b in label.as_bytes():
            if b < 32 or b == 34 or b == 92:
                raise Error("unsafe error label")
        return json_reply(status, String('{"error":"', label, '"}'), cap)


def _bound(
    var source: String, field: IntegerField, result: FieldResult
) -> Binding:
    var code = String()
    if result.error:
        code = result.error.value().code.copy()
    return Binding(result.value, source^, field.name.copy(), code^)


def path_uint(
    route: RouteResult, var name: String, low: UInt64, high: UInt64
) raises -> Binding:
    """Require an unpadded decimal capture within inclusive bounds.

    Args:
        route: Router result containing path captures.
        name: Capture key to look up without further decoding.
        low: Smallest accepted value.
        high: Largest accepted value.

    Returns:
        A path binding with the value or a missing or invalid_decimal_or_range
        failure code.

    Raises:
        If low exceeds high.
    """
    var field = IntegerField(name.copy(), low, high)
    if name not in route.params:
        return Binding(None, "path", name^, "missing")
    ref raw = route.params[name]
    try:
        var n = parse_decimal(raw.as_bytes(), field.maximum, False)
        if n >= field.minimum:
            return Binding(n, "path", name^, "")
    except:
        pass
    return Binding(None, "path", name^, "invalid_decimal_or_range")


def query_uint(
    req: WireRequest,
    var name: String,
    low: UInt64,
    high: UInt64,
    default: Optional[UInt64] = None,
) raises -> Binding:
    """Read one form key. Only absence permits a configured default.

    Args:
        req: Request whose target supplies the query after the first '?'.
        name: Key to match after form decoding.
        low: Inclusive minimum.
        high: Inclusive maximum.
        default: In-range fallback for a missing key; None requires the key.

    Returns:
        A query binding with the integer or fallback. Malformed forms,
        duplicate keys and invalid values produce failed bindings.

    Raises:
        If low exceeds high or the configured default is outside the range.
    """
    var field = IntegerField(name^, low, high, default)
    var sep = req.target.find("?").or_else(-1)
    var start = sep + 1 if sep >= 0 else len(req.target.as_bytes())
    try:
        var result = form_integer(
            field, req.target.as_bytes()[start:], use_default=True
        )
        return _bound("query", field, result)
    except:
        return Binding(None, "query", field.name.copy(), "invalid_form")


def json_uint(
    req: WireRequest, var name: String, low: UInt64, high: UInt64
) raises -> Binding:
    """Require exact JSON media and one decoded occurrence of the named integer.

    Args:
        req: Request with content-type exactly application/json and a JSON
            object body (65536-byte limit, depth limit 16).
        name: Decoded top-level member name.
        low: Inclusive minimum.
        high: Inclusive maximum.

    Returns:
        A body binding with the unsigned integer or a failure for unsupported
        media, invalid JSON, a missing or repeated key, or an invalid value.

    Raises:
        If low exceeds high.
    """
    var field = IntegerField(name^, low, high)
    if (
        "content-type" not in req.headers
        or req.headers["content-type"] != "application/json"
    ):
        return Binding(None, "body", field.name.copy(), "unsupported_media")
    try:
        # RC5 checks the entire object and reports duplicate even for escaped aliases.
        return _bound("body", field, json_integer(field, Span(req.body)))
    except:
        return Binding(None, "body", field.name.copy(), "invalid_json")


def request_path(req: WireRequest) -> String:
    """Return an owned raw path before the first query separator.

    Args:
        req: Request whose target is split without percent decoding.

    Returns:
        The prefix before the first '?' or the entire target if absent.
    """
    var parts = req.target.split("?")
    if not parts:
        return String()
    return String(parts[0])


def stream_reply[S: ChunkSource](
    var source: S, var content_type: String = "application/octet-stream"
) -> StreamReply[S]:
    """Transfer source ownership. The HTTP encoder validates the media type.

    Parameters:
        S: Producer type.

    Args:
        source: Nonblocking producer; released on cancellation or EOF.
        content_type: Defaults to application/octet-stream.

    Returns:
        Lazy reply to return from the route handler.
    """
    return StreamReply[S](source^, content_type^)
