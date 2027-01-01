"""Router: RouteStatus, RouteResult, Router."""


@fieldwise_init
struct RouteStatus(Equatable, ImplicitlyCopyable):
    """Route status with code."""

    var code: Int
    """Code for RouteStatus."""
    comptime matched = Self(0)
    """Matched for RouteStatus."""
    comptime not_found = Self(1)
    """Not found for RouteStatus."""
    comptime method_not_allowed = Self(2)
    """Method not allowed for RouteStatus."""

    def __eq__(self, other: Self) -> Bool:
        """Compare the two values for equality.

        Args:
            other: Value to compare against.

        Returns:
            The Bool result of `__eq__`.
        """
        return self.code == other.code


@fieldwise_init
struct RouteResult(Movable):
    """Match outcome. Read route_id only for a match; allow lists permitted methods.
    """

    var status: RouteStatus
    """Status for RouteResult."""
    var route_id: Optional[Int]
    """Route id for RouteResult."""
    var params: Dict[String, String]
    """Params for RouteResult."""
    var allow: List[String]
    """Allow for RouteResult."""


@fieldwise_init
struct _Segment(Copyable, Movable):
    var value: String
    var parameter: Bool


@fieldwise_init
struct _Route(Movable):
    var method: String
    var segments: List[_Segment]
    var id: Int
    var literals: Int

    def matches_path(self, parts: List[StringSpan[_]]) -> Bool:
        if len(self.segments) != len(parts):
            return False
        for i in range(len(parts)):
            ref segment = self.segments[i]
            if not segment.parameter and segment.value != parts[i]:
                return False
        return True


def _path_segments(path: StringSpan[_]) raises -> List[StringSpan[path.origin]]:
    if not path.startswith("/") or "?" in path or "#" in path:
        raise Error("expected an absolute path only")
    if path == "/":
        return []
    var pieces = path[byte=1:].split("/")
    for part in pieces:
        if not part or part == "." or part == "..":
            raise Error("empty and dot path segments are not supported")
    return pieces^


def _validate_method(method: String) raises:
    if not method:
        raise Error("method must not be empty")
    for byte in method.as_bytes():
        if byte < UInt8(65) or byte > UInt8(90):
            raise Error("this prototype accepts uppercase ASCII methods only")


@fieldwise_init
struct RouteConflict(Movable):
    """Owned registration conflict. Patterns are raw declarations, not log-safe.

    Positions are zero-based literal-vs-parameter differences. The synthetic
    example is empty if a required literal is not URI-unreserved ASCII.
    """

    var kind: String
    """Conflict category reported by register_checked."""
    var existing_method: String
    """Method of the first conflicting registration."""
    var existing_pattern: String
    """Registered path reconstructed with its parameter names."""
    var existing_id: Int
    """Application identifier of the registered route."""
    var proposed_method: String
    """Method supplied for the rejected registration."""
    var proposed_pattern: String
    """Rejected path declaration, including parameter names."""
    var proposed_id: Int
    """Application identifier supplied for the rejected route."""
    var positions: List[Int]
    """Zero-based segments where exactly one route uses a parameter."""
    var example_path: String
    """Synthetic overlapping path, empty for unsafe literals."""


def _conflict(
    var kind: String, rule: _Route, method: String, pattern: String,
    route_id: Int, segments: List[_Segment],
) -> RouteConflict:
    var previous = String("/")
    var example = String("/")
    var positions = List[Int]()
    var safe = True
    for i in range(len(segments)):
        ref old = rule.segments[i]
        ref new = segments[i]
        if i:
            previous += "/"
            example += "/"
        if old.parameter:
            previous += "{"
            previous += old.value
            previous += "}"
        else:
            previous += old.value
        if old.parameter != new.parameter:
            positions.append(i)
        if old.parameter and new.parameter:
            example += "x"
            continue
        var literal = new.value.copy() if old.parameter else old.value.copy()
        for b in literal.as_bytes():
            if not (
                48 <= Int(b) <= 57 or 65 <= Int(b) <= 90 or 97 <= Int(b) <= 122
                or Int(b) == 45 or Int(b) == 46 or Int(b) == 95 or Int(b) == 126
            ):
                safe = False
                break
        example += literal
    if not safe:
        example = String()
    return RouteConflict(
        kind^, rule.method.copy(), previous^, rule.id,
        method.copy(), pattern.copy(), route_id, positions^, example^,
    )


struct Router(Movable):
    """Exact segment matcher; callers own URL parsing and normalization."""

    var _routes: List[_Route]
    comptime _index_threshold = 16
    var _by_first: Dict[UInt64, Int]
    var _buckets: List[List[Int]]
    var _parameters: List[Int]

    var _strict_go_registration: Bool

    def __init__(out self, *, strict_go_registration: Bool = False):
        """Optionally reject Go-style GET/HEAD conflicts on exact segment paths.

        Args:
            strict_go_registration: Enable stricter route conflict checks. Defaults to False.
        """
        self._strict_go_registration = strict_go_registration
        self._routes = List[_Route]()
        self._by_first = Dict[UInt64, Int]()
        self._buckets = List[List[Int]]()
        self._parameters = List[Int]()

    def _index_route(mut self, index: Int) raises:
        ref segments = self._routes[index].segments
        if len(segments) and segments[0].parameter:
            self._parameters.append(index)
            return
        # Hash collisions share a bucket; matches_path checks every literal.
        var key = hash(segments[0].value[byte=:]) if len(segments) else 0
        if key not in self._by_first:
            self._by_first[key] = len(self._buckets)
            self._buckets.append(List[Int]())
        self._buckets[self._by_first[key]].append(index)

    def _bucket(self, parts: List[StringSpan[_]]) -> Int:
        if len(self._routes) < Self._index_threshold:
            return -1
        if not len(parts):
            return self._by_first.get(0, -1)
        return self._by_first.get(hash(parts[0]), -1)

    def register(
        mut self, method: String, pattern: String, route_id: Int
    ) raises:
        """Register a method and path pattern under the supplied route ID.

        Args:
            method: HTTP request method.
            pattern: Pattern to match.
            route_id: Identifier returned on a successful route match.

        Raises:
            Reported failures include: empty, malformed or duplicate parameter; parameters must occupy a complete segment; overlapping HEAD path is not contained in GET path; duplicate or ambiguous route pattern for this method.
        """
        _ = self._register[False](method, pattern, route_id)

    def register_checked(
        mut self, method: String, pattern: String, route_id: Int
    ) raises -> Optional[RouteConflict]:
        """Register on success (None), or return the first conflict without mutation.

        Invalid methods and malformed patterns still raise as in register().
        Kinds: same_shape, crossing, head_not_subset (strict mode only).

        Args:
            method: Uppercase ASCII request method.
            pattern: Path declaration with whole-segment parameters.
            route_id: Application identifier returned on a match.

        Returns:
            None after insertion, otherwise an owned conflict description.

        Raises:
            If the method or path declaration is malformed.
        """
        return self._register[True](method, pattern, route_id)

    def _register[explain: Bool](
        mut self, method: String, pattern: String, route_id: Int
    ) raises -> Optional[RouteConflict]:
        _validate_method(method)
        var segments = List[_Segment]()
        # Reuse the capture map specialization for duplicate detection.
        var names = Dict[String, String]()
        var literals = 0
        for part in _path_segments(pattern):
            if part.startswith("{") and part.endswith("}"):
                var name = String(part[byte = 1 : len(part.as_bytes()) - 1])
                if not name or "{" in name or "}" in name or name in names:
                    raise Error("empty, malformed or duplicate parameter")
                names[name.copy()] = String()
                segments.append(_Segment(name^, True))
            else:
                if "{" in part or "}" in part:
                    raise Error("parameters must occupy a complete segment")
                segments.append(_Segment(String(part), False))
                literals += 1
        for index in range(len(self._routes)):
            ref rule = self._routes[index]
            var same_method = rule.method == method
            var get_head = self._strict_go_registration and (
                (rule.method == "GET" and method == "HEAD")
                or (rule.method == "HEAD" and method == "GET")
            )
            if (not same_method and not get_head) or len(rule.segments) != len(
                segments
            ):
                continue
            var overlap = True
            var old_narrower = False
            var new_narrower = False
            for i in range(len(segments)):
                ref old = rule.segments[i]
                ref new = segments[i]
                if (
                    not old.parameter
                    and not new.parameter
                    and old.value != new.value
                ):
                    overlap = False
                    break
                old_narrower = old_narrower or (
                    not old.parameter and new.parameter
                )
                new_narrower = new_narrower or (
                    not new.parameter and old.parameter
                )
            if not overlap:
                continue
            # HEAD is narrower in method, so its path set must fit inside GET's.
            if get_head and (
                old_narrower if rule.method == "GET" else new_narrower
            ):
                comptime if explain:
                    return _conflict(
                        "head_not_subset", rule, method, pattern, route_id, segments
                    )
                raise Error(
                    "overlapping HEAD path is not contained in GET path"
                )
            if same_method and old_narrower == new_narrower:
                comptime if explain:
                    return _conflict(
                        "crossing" if old_narrower else "same_shape",
                        rule, method, pattern, route_id, segments,
                    )
                raise Error(
                    "duplicate or ambiguous route pattern for this method"
                )
        self._routes.append(
            _Route(method.copy(), segments^, route_id, literals)
        )
        # Only accepted registrations reach the index. Backfill once.
        var count = len(self._routes)
        if count == Self._index_threshold:
            for i in range(count):
                self._index_route(i)
        elif count > Self._index_threshold:
            self._index_route(count - 1)
        return None

    def allowed_methods(self, path: String) raises -> List[String]:
        """Return sorted, distinct methods for an exact path (GET implies HEAD).

        A valid unmatched path yields an empty list; invalid paths raise as in route().

        Args:
            path: Path to use.

        Returns:
            The List[String] result of `allowed_methods`.

        Raises:
            Propagates errors from the underlying router operations.
        """
        return self._allowed_methods(_path_segments(path))

    def _allowed_methods(self, parts: List[StringSpan[_]]) -> List[String]:
        var allow = List[String]()
        var bucket = self._bucket(parts)
        var indexed = len(self._routes) >= Self._index_threshold
        var count = len(self._parameters) if indexed else len(self._routes)
        var literals = len(self._buckets[bucket]) if bucket >= 0 else 0
        for i in range(count + literals):
            var index = i
            if indexed:
                index = (
                    self._parameters[i] if i
                    < count else self._buckets[bucket][i - count]
                )
            ref rule = self._routes[index]
            if rule.matches_path(parts) and rule.method not in allow:
                allow.append(rule.method.copy())
        if "GET" in allow and "HEAD" not in allow:
            allow.append("HEAD")
        sort(allow)
        return allow^

    def route(self, method: String, path: String) raises -> RouteResult:
        """Match a method and absolute path, including method and Allow information.

        Args:
            method: HTTP request method.
            path: Path to use.

        Returns:
            The RouteResult result of `route`.

        Raises:
            Propagates errors from the underlying router operations.
        """
        _validate_method(method)
        var parts = _path_segments(path)
        var best = -1
        var priority = 0
        var bucket = self._bucket(parts)
        var indexed = len(self._routes) >= Self._index_threshold
        var count = len(self._parameters) if indexed else len(self._routes)
        var literals = len(self._buckets[bucket]) if bucket >= 0 else 0
        for i in range(count + literals):
            var index = i
            if indexed:
                index = (
                    self._parameters[i] if i
                    < count else self._buckets[bucket][i - count]
                )
            ref rule = self._routes[index]
            var rank = 0
            if rule.method == method:
                rank = 2
            elif method == "HEAD" and rule.method == "GET":
                rank = 1
            if rank == 0 or not rule.matches_path(parts):
                continue
            if rank > priority or (
                rank == priority and rule.literals > self._routes[best].literals
            ):
                best = index
                priority = rank
        var params = Dict[String, String]()
        if best >= 0:
            ref rule = self._routes[best]
            for i in range(len(parts)):
                if rule.segments[i].parameter:
                    params[rule.segments[i].value.copy()] = String(parts[i])
            return RouteResult(
                RouteStatus.matched, rule.id, params^, List[String]()
            )
        var allow = self._allowed_methods(parts)
        if len(allow) > 0:
            return RouteResult(
                RouteStatus.method_not_allowed, None, params^, allow^
            )
        return RouteResult(RouteStatus.not_found, None, params^, allow^)
