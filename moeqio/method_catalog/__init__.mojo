"""Method discovery by exact path; callers own request-target parsing."""


@fieldwise_init
struct MethodResult(Movable):
    """Method result with status, allow."""

    var status: Int
    """Status for MethodResult."""
    var allow: List[String]
    """Allow for MethodResult."""


struct MethodCatalog(Movable):
    """Method catalog with _resources."""

    var _resources: Dict[String, List[String]]

    def __init__(out self):
        """Initialize MethodCatalog using the supplied configuration."""
        self._resources = {}

    def register(mut self, method: String, path: String) raises:
        """Register a method and path pattern under the supplied route ID.

        Args:
            method: HTTP request method.
            path: Path to use.

        Raises:
            Reported failures include: expected absolute literal path; empty method; expected uppercase ASCII method.
        """
        if not path.startswith("/") or "?" in path or "#" in path:
            raise Error("expected absolute literal path")
        if not method:
            raise Error("empty method")
        for b in method.as_bytes():
            if b < 65 or b > 90:
                raise Error("expected uppercase ASCII method")
        if path not in self._resources:
            self._resources[path.copy()] = ["OPTIONS"]
        ref methods = self._resources[path]
        if method not in methods:
            methods.append(method.copy())
            sort(methods)

    def lookup(self, method: String, path: String) raises -> MethodResult:
        """Lookup for MethodCatalog.

        Args:
            method: HTTP request method.
            path: Path to use.

        Returns:
            The MethodResult result of `lookup`.

        Raises:
            Propagates errors from the underlying method catalog operations.
        """
        if path not in self._resources:
            return MethodResult(404, [])
        ref methods = self._resources[path]
        if method == "OPTIONS":
            return MethodResult(204, methods.copy())
        if method not in methods:
            return MethodResult(405, methods.copy())
        return MethodResult(200, [])
