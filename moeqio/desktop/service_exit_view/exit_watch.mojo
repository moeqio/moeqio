"""Observe a direct child once on the GTK default context."""
from std.ffi import external_call, c_int
from std.memory import Layout, alloc


@fieldwise_init
struct _Watch(Movable):
    var fd: c_int
    var source: UInt32
    var pid: c_int
    var user: Int


comptime _P = Pointer[_Watch, MutUntrackedOrigin]


def _ready[
    notify: def(Int, Int) thin -> None
](fd: c_int, mask: c_int, addr: Int) abi("C") -> c_int:
    var p = _P(unsafe_from_address=addr)
    var status = c_int(0)
    # Only wait after readable pidfd; this watch has exclusive reap rights.
    if not (mask & 1):
        return 1
    if (
        external_call["waitpid", c_int](p[].pid, Pointer(to=status), c_int(0))
        < 0
    ):
        if (
            external_call[
                "__errno_location", Pointer[c_int, MutUntrackedOrigin]
            ]()[]
            == 4
        ):
            return 1
        p[].source = 0
        notify(p[].user, 256)
        return 0
    p[].source = 0
    var sig = Int(status) & 127
    notify(p[].user, -sig if sig else (Int(status) >> 8) & 255)
    return 0


struct ExitWatch[notify: def(Int, Int) thin -> None](Movable):
    """Keep alive through notification. Dropping early returns wait ownership.

    Parameters:
        notify: Receive the context and child status on the main loop.
    """

    var _state: _P

    def __init__(out self, pid: Int, user: Int) raises:
        """Register notify(user, exit code, negative signal or 256 for wait error).

        Args:
            pid: Positive process ID of the child this watch may reap.
            user: Context passed to notify.

        Raises:
            Error: If the PID is invalid or opening or registering its pidfd fails.
        """
        if pid <= 0 or pid > 2147483647:
            raise Error("invalid child pid")
        var fd = external_call["pidfd_open", c_int](c_int(pid), UInt32(0))
        if fd < 0:
            raise Error("pidfd_open failed")
        var p = alloc(Layout[_Watch].single()).unsafe_leak()
        p.unsafe_write(_Watch(fd, 0, c_int(pid), user))
        p[].source = external_call["g_unix_fd_add", UInt32](
            fd, c_int(1), _ready[Self.notify], Int(p)
        )
        if not p[].source:
            _ = external_call["close", c_int](fd)
            _ = p.unsafe_take_pointee()
            p.unsafe_free()
            raise Error("pidfd registration failed")
        self._state = p

    def __deinit__(deinit self):
        """Remove any pending event source and close the pidfd without killing the child."""
        var state = self._state.unsafe_take_pointee()
        if state.source:
            _ = external_call["g_source_remove", c_int](state.source)
        _ = external_call["close", c_int](state.fd)
        self._state.unsafe_free()
