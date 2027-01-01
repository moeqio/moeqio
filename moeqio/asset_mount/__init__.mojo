"""Asset mount: MountMatch, MountTable."""


def _canonical(path: String) -> Bool:
    if not path.startswith("/"):
        return False
    var parts = path.split("/")
    for i in range(1, len(parts)):
        ref part = parts[i]
        if not part:
            if i == len(parts) - 1:
                continue
            return False
        if part == "." or part == "..":
            return False
        for raw in part.as_bytes():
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
                return False
    return True


@fieldwise_init
struct MountMatch(Copyable, Movable):
    """Mount match with handler_id, suffix."""

    var handler_id: Int
    """Handler id for MountMatch."""
    var suffix: String
    """Suffix for MountMatch."""


@fieldwise_init
struct _Mount(Movable):
    var prefix: String
    var handler_id: Int


struct MountTable(Movable):
    """Mount table with _mounts."""

    var _mounts: List[_Mount]

    def __init__(out self):
        """Initialize MountTable using the supplied configuration."""
        self._mounts = List[_Mount]()

    def register(mut self, prefix: String, handler_id: Int) raises:
        """Register a method and path pattern under the supplied route ID.

        Args:
            prefix: Prefix (String).
            handler_id: Handler id (Int).

        Raises:
            Reported failures include: mount must be a canonical slash-terminated path; duplicate mount.
        """
        if not prefix.endswith("/") or not _canonical(prefix):
            raise Error("mount must be a canonical slash-terminated path")
        for i in range(len(self._mounts)):
            ref mount = self._mounts[i]
            if prefix == mount.prefix:
                raise Error("duplicate mount")
        self._mounts.append(_Mount(prefix.copy(), handler_id))

    def lookup(self, path: String) -> Optional[MountMatch]:
        """Lookup for MountTable.

        Args:
            path: Path to use.

        Returns:
            The Optional[MountMatch] result of `lookup`.
        """
        if not _canonical(path):
            return None
        var longest = 0
        var handler_id = 0
        for i in range(len(self._mounts)):
            ref mount = self._mounts[i]
            var size = len(mount.prefix.as_bytes())
            if size > longest and path.startswith(mount.prefix):
                longest = size
                handler_id = mount.handler_id
        if longest == 0:
            return None
        return MountMatch(handler_id, String(path[byte=longest:]))
