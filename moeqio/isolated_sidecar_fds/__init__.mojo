"""Fixed Linux sidecar; only standard descriptors survive spawn."""
from std.ffi import c_int, external_call


struct IsolatedSidecar[path: StaticString](Movable):
    """Isolated sidecar with _pid, _fd.

    Parameters:
        path: Path to use.
    """

    var _pid: c_int
    var _fd: c_int

    def __init__(out self) raises:
        """Initialize IsolatedSidecar using the supplied configuration.

        Raises:
            Propagates errors from the underlying isolated sidecar fds operations.
        """
        self._fd = -1
        self._pid = external_call["msvc_isolated_sidecar_start", c_int](
            Self.path.unsafe_ptr(), Pointer(to=self._fd)
        )
        if self._pid < 0:
            raise Error(String("sidecar launch errno ", -Int(self._pid)))

    def __deinit__(deinit self):
        """Deinit for IsolatedSidecar."""
        if self._fd >= 0:
            external_call["msvc_sidecar_drop", NoneType](self._pid, self._fd)

    def _active(self) raises:
        if self._fd < 0:
            raise Error("sidecar already reaped")

    def _finish(mut self, rc: c_int) raises -> Int:
        if rc >= 0 or rc == -10:  # ECHILD: ownership lost, never try again
            _ = external_call["close", c_int](self._fd)
            self._fd = -1
        if rc < 0:
            raise Error(String("sidecar wait/stop errno ", -Int(rc)))
        return Int(rc)

    def poll(mut self) raises -> Optional[Int]:
        """Poll for IsolatedSidecar.

        Returns:
            The Optional[Int] result of `poll`.

        Raises:
            Propagates errors from the underlying isolated sidecar fds operations.
        """
        self._active()
        var rc = external_call["msvc_sidecar_poll", c_int](self._pid)
        if rc == -11 or rc == -4:  # EAGAIN / EINTR: no status collected
            return None
        return self._finish(rc)

    def stop(mut self) raises -> Int:
        """Stop for IsolatedSidecar.

        Returns:
            The Int result of `stop`.

        Raises:
            Propagates errors from the underlying isolated sidecar fds operations.
        """
        self._active()
        var rc = external_call["msvc_sidecar_stop", c_int](self._pid, self._fd)
        return self._finish(rc)
