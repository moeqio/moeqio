"""Window: Windows."""

from std.ffi import c_int, external_call


struct Windows(Movable):
    """Windows with _handle."""

    var _handle: Int

    def __init__(out self) raises:
        """Initialize Windows using the supplied configuration.

        Raises:
            Reported failures include: nonroot sandboxed WebKit display required.
        """
        self._handle = external_call["wg_new", Int]()
        if not self._handle:
            raise Error("nonroot sandboxed WebKit display required")

    def __deinit__(deinit self):
        """Deinit for Windows."""
        external_call["wg_free", NoneType](self._handle)

    def open_trusted(self) raises:
        """Open trusted for Windows.

        Raises:
            Reported failures include: owner already open.
        """
        if not external_call["wg_open", c_int](self._handle, c_int(0)):
            raise Error("owner already open")

    def open_peer(self) raises:
        """Open peer for Windows.

        Raises:
            Reported failures include: peer already open.
        """
        if not external_call["wg_open", c_int](self._handle, c_int(1)):
            raise Error("peer already open")

    def reload_owner(self):
        """Reload owner for Windows."""
        external_call["wg_reload", NoneType](self._handle)

    def wait_reply(self, slot: Int, allowed: Bool) raises:
        """Wait reply for Windows.

        Args:
            slot: Slot (Int).
            allowed: Allowed (Bool).

        Raises:
            Reported failures include: unexpected document reply.
        """
        if external_call["wg_reply", c_int](self._handle, c_int(slot)) != c_int(
            allowed
        ):
            raise Error("unexpected document reply")
