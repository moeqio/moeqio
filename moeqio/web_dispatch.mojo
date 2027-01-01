"""Web dispatch: WebResponse, dispatch."""

from .router import RouteResult, RouteStatus


struct WebResponse(Movable):
    """In-memory text response. Wire order: single-valued header map, appended fields, then cookies.
    """

    var status: Int
    """Status for WebResponse."""
    var body: String
    """Body for WebResponse."""
    var headers: Dict[String, String]
    """Headers for WebResponse."""

    var _fields: List[Tuple[String, String]]
    var cookies: List[String]
    """Cookies for WebResponse."""

    def __init__(out self, status: Int, var body: String = ""):
        """Initialize WebResponse using the supplied configuration.

        Args:
            status: Status (Int).
            body: Body (String) transferred to the callee. Defaults to "".
        """
        self.status = status
        self.body = body^
        self.headers = Dict[String, String]()
        self._fields = List[Tuple[String, String]]()
        self.cookies = List[String]()

    def add_header(mut self, var name: String, var value: String):
        """Append one field line without replacing, joining, or splitting values.

        Args:
            name: Name (String) transferred to the callee.
            value: Value (String) transferred to the callee.
        """
        self._fields.append((name^, value^))

    def add_cookie(mut self, var value: String):
        """Append one Set-Cookie field value without joining or parsing it.

        Args:
            value: Value (String) transferred to the callee.
        """
        self.cookies.append(value^)


def dispatch(
    method: String,
    result: RouteResult,
    handler: def(String, Int, Dict[String, String]) raises thin -> WebResponse,
) raises -> WebResponse:
    """Pass the original request method alongside its Router.route result.

    Args:
        method: HTTP request method.
        result: Result (RouteResult).
        handler: Handler (def(String, Int, Dict[String, String]) raises thin -> WebResponse).

    Returns:
        The WebResponse result of `dispatch`.

    Raises:
        Reported failures include: invalid route result for dispatch.
    """
    if result.status == RouteStatus.not_found:
        return WebResponse(404)
    if result.status == RouteStatus.method_not_allowed:
        var response = WebResponse(405)
        response.headers["Allow"] = String(", ").join(result.allow)
        return response^
    if result.status != RouteStatus.matched or not result.route_id:
        raise Error("invalid route result for dispatch")
    var response = handler(method, result.route_id.value(), result.params)
    if method == "HEAD":
        response.body = ""
    return response^
