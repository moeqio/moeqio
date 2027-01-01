"""Mount redirect: GetDecision, RedirectMountTable."""

from moeqio.asset_mount import MountTable, _canonical


@fieldwise_init
struct GetDecision(Movable):
    """Get decision with status, location, handler_id."""

    var status: Int
    """Status for GetDecision."""
    var location: String
    """Location for GetDecision."""
    var handler_id: Optional[Int]
    """Handler id for GetDecision."""


struct RedirectMountTable(Movable):
    """Redirect mount table with _subtrees, _exact."""

    var _subtrees: MountTable
    var _exact: Dict[String, Int]

    def __init__(out self):
        """Initialize RedirectMountTable using the supplied configuration."""
        self._subtrees = MountTable()
        self._exact = Dict[String, Int]()

    def register(mut self, pattern: String, handler_id: Int) raises:
        """Register a method and path pattern under the supplied route ID.

        Args:
            pattern: Pattern to match.
            handler_id: Handler id (Int).

        Raises:
            Reported failures include: invalid or duplicate exact path.
        """
        if pattern.endswith("/"):
            self._subtrees.register(pattern, handler_id)
        else:
            if not _canonical(pattern) or pattern in self._exact:
                raise Error("invalid or duplicate exact path")
            self._exact[pattern.copy()] = handler_id

    def decide_get(self, target: String) raises -> GetDecision:
        """Decide get for RedirectMountTable.

        Args:
            target: Target (String).

        Returns:
            The GetDecision result of `decide_get`.

        Raises:
            Reported failures include: expected canonical literal path; expected encoded query without fragment.
        """
        var q = target.find("?").or_else(-1)
        var path = target.copy() if q < 0 else String(target[byte=:q])
        if not _canonical(path):
            raise Error("expected canonical literal path")
        var query = String()
        if q >= 0 and q + 1 < len(target.as_bytes()):
            query = String(target[byte=q:])
            for b in query.as_bytes():
                if b <= 32 or b >= 127 or b == 35:
                    raise Error("expected encoded query without fragment")
        if path in self._exact:
            return GetDecision(200, "", self._exact[path])
        if not path.endswith("/"):
            var slashed = String(path, "/")
            var candidate = self._subtrees.lookup(slashed)
            # An ancestor matches too, but only a subtree root has no suffix.
            if candidate and not candidate.value().suffix:
                return GetDecision(301, String(slashed, query), None)
        var hit = self._subtrees.lookup(path)
        if hit:
            return GetDecision(200, "", hit.value().handler_id)
        return GetDecision(404, "", None)