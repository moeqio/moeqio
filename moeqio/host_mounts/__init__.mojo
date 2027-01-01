"""Host mounts: HostMountTable."""

from moeqio.asset_mount import MountMatch, MountTable


def _canonical_host(host: String) -> Bool:
    if not host or len(host.as_bytes()) > 253:
        return False
    for label in host.split("."):
        if not label or len(label.as_bytes()) > 63:
            return False
        if label.startswith("-") or label.endswith("-"):
            return False
        for byte in label.as_bytes():
            var b = Int(byte)
            if not (97 <= b <= 122 or 48 <= b <= 57 or b == 45):
                return False
    return True


@fieldwise_init
struct _Site(Movable):
    var host: String
    var mounts: MountTable


struct HostMountTable(Movable):
    """Host mount table with _generic, _sites."""

    var _generic: MountTable
    var _sites: List[_Site]

    def __init__(out self):
        """Initialize HostMountTable using the supplied configuration."""
        self._generic = MountTable()
        self._sites = List[_Site]()

    def register(
        mut self, host: String, prefix: String, handler_id: Int
    ) raises:
        """Register a method and path pattern under the supplied route ID.

        Args:
            host: Host (String).
            prefix: Prefix (String).
            handler_id: Handler id (Int).

        Raises:
            Reported failures include: mount host must be a canonical lower-case DNS name.
        """
        if not host:
            self._generic.register(prefix, handler_id)
            return
        if not _canonical_host(host):
            raise Error("mount host must be a canonical lower-case DNS name")
        for i in range(len(self._sites)):
            ref site = self._sites[i]
            if site.host == host:
                site.mounts.register(prefix, handler_id)
                return
        var mounts = MountTable()
        mounts.register(prefix, handler_id)
        self._sites.append(_Site(host.copy(), mounts^))

    def lookup(self, host: String, path: String) -> Optional[MountMatch]:
        """Lookup for HostMountTable.

        Args:
            host: Host (String).
            path: Path to use.

        Returns:
            The Optional[MountMatch] result of `lookup`.
        """
        if not _canonical_host(host):
            return None
        for i in range(len(self._sites)):
            ref site = self._sites[i]
            if host == site.host:
                var found = site.mounts.lookup(path)
                if found:
                    return found^
                break
        return self._generic.lookup(path)
