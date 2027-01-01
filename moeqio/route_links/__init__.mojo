"""Route links: RouteLinks."""

from moeqio.router import Router, RouteResult, RouteStatus


def _check_segment(text: String) raises:
    # Raw paths only: don't encode bytes that Router would return undecoded.
    if not text or text == "." or text == "..":
        raise Error("empty or dot segment")
    for raw in text.as_bytes():
        var b = Int(raw)
        if not (
            65 <= b <= 90
            or 97 <= b <= 122
            or 48 <= b <= 57
            or b == 45
            or b == 46
            or b == 95
            or b == 126
        ):
            raise Error("link segments require URI-unreserved ASCII")


@fieldwise_init
struct _Template(Movable):
    var method: String
    var pattern: String


struct RouteLinks(Movable):
    """Register once for matching and origin-relative path generation."""

    var _router: Router
    var _templates: Dict[Int, _Template]

    def __init__(out self, *, strict_go_registration: Bool = False):
        """Initialize RouteLinks using the supplied configuration.

        Args:
            strict_go_registration: Enable stricter route conflict checks. Defaults to False.
        """
        self._router = Router(strict_go_registration=strict_go_registration)
        self._templates = Dict[Int, _Template]()

    def register(
        mut self, method: String, pattern: String, route_id: Int
    ) raises:
        """Register a method and path pattern under the supplied route ID.

        Args:
            method: HTTP request method.
            pattern: Pattern to match.
            route_id: Identifier returned on a successful route match.

        Raises:
            Reported failures include: duplicate link ID.
        """
        if route_id in self._templates:
            raise Error("duplicate link ID")
        if pattern != "/":
            var parts = pattern.split("/")
            for i in range(1, len(parts)):
                if not parts[i].startswith("{"):
                    _check_segment(String(parts[i]))
        self._router.register(method, pattern, route_id)
        self._templates[route_id] = _Template(method.copy(), pattern.copy())

    def route(self, method: String, path: String) raises -> RouteResult:
        """Match a method and absolute path, including method and Allow information.

        Args:
            method: HTTP request method.
            path: Path to use.

        Returns:
            The RouteResult result of `route`.

        Raises:
            Propagates errors from the underlying route links operations.
        """
        return self._router.route(method, path)

    def path_for(
        self, route_id: Int, params: Dict[String, String]
    ) raises -> String:
        """Path for for RouteLinks.

        Args:
            route_id: Identifier returned on a successful route match.
            params: Params (Dict[String, String]).

        Returns:
            The String result of `path_for`.

        Raises:
            Reported failures include: unknown link ID; missing link parameter: ; link resolves to another route; link parameters do not match.
        """
        if route_id not in self._templates:
            raise Error("unknown link ID")
        ref rule = self._templates[route_id]
        var path = String("/")
        if rule.pattern != "/":
            var parts = rule.pattern.split("/")
            for i in range(1, len(parts)):
                if i > 1:
                    path += "/"
                var part = String(parts[i])
                if part.startswith("{"):
                    var key = String(part[byte = 1 : len(part.as_bytes()) - 1])
                    if key not in params:
                        raise Error("missing link parameter: " + key)
                    _check_segment(params[key])
                    path += params[key]
                else:
                    path += part
        # Use the live router's precedence, including registrations made later.
        var found = self.route(rule.method, path)
        if (
            found.status != RouteStatus.matched
            or found.route_id.value() != route_id
        ):
            raise Error("link resolves to another route")
        if found.params != params:
            raise Error("link parameters do not match")
        return path^
