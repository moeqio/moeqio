"""Authority mount: lookup_authority."""

from moeqio.asset_mount import MountMatch
from moeqio.host_mounts import HostMountTable


def lookup_authority(
    mounts: HostMountTable, authority: String, path: String
) -> Optional[MountMatch]:
    """Match a canonical DNS host with an optional nonempty ASCII decimal port.

    Invalid authorities, like unmatched paths, return None. The port is routing
    syntax only; no connection or numeric service-port conversion is performed.

    Args:
        mounts: Mounts (HostMountTable).
        authority: Authority (String).
        path: Path to use.

    Returns:
        The Optional[MountMatch] result of `lookup_authority`.
    """
    var colon = authority.find(":").or_else(-1)
    if colon < 0:
        return mounts.lookup(authority, path)
    var data = authority.as_bytes()
    if colon + 1 == len(data):
        return None
    for i in range(colon + 1, len(data)):
        if not (48 <= Int(data[i]) <= 57):
            return None
    return mounts.lookup(String(authority[byte=:colon]), path)