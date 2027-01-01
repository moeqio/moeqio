"""Deadline-bounded accept for a filesystem AF_UNIX listener on Linux."""
from std.ffi import c_int, external_call
from std.sys._libc_errno import ErrNo, get_errno
from moeqio.net.loop_client import loop_deadline_ms


comptime _NONBLOCK = c_int(0x800)
comptime _CLOEXEC = c_int(0x80000)


struct Stream(Movable):
    """Stream with _fd."""

    var _fd: c_int

    def __init__(out self, *, _owned_fd: c_int):
        """Initialize Stream using the supplied configuration.

        Args:
            _owned_fd: Owned fd (c_int).
        """
        self._fd = _owned_fd

    def fileno(self) -> c_int:
        """Borrow for nonblocking I/O. Do not close or retain past destruction.

        Returns:
            The value of `self._fd`.
        """
        return self._fd

    def __deinit__(deinit self):
        """Deinit for Stream."""
        _ = external_call["close", c_int](self._fd)


struct Listener(Movable):
    """Listener with _fd."""

    var _fd: c_int

    def __init__(out self, path: String) raises:
        """Initialize Listener using the supplied configuration.

        Args:
            path: Path to use.

        Raises:
            Reported failures include: could not set nonblocking listener.
        """
        var fd = external_call["moeqio_unix_listen", c_int](
            path.as_bytes().unsafe_ptr(), UInt(path.byte_length())
        )
        if fd < 0:
            raise Error(String("Unix listen failed (errno ", -fd, ")"))
        var flags = external_call["fcntl", c_int](
            fd, c_int(3), c_int(0)
        )  # F_GETFL
        if (
            flags < 0
            or external_call["fcntl", c_int](fd, c_int(4), flags | _NONBLOCK)
            < 0
        ):
            _ = external_call["close", c_int](fd)
            raise Error("could not set nonblocking listener")
        self._fd = fd

    def fileno(self) -> c_int:
        """Borrow only; never clear O_NONBLOCK or close through the borrowed fd.

        Returns:
            The value of `self._fd`.
        """
        return self._fd

    def close(mut self):
        """Close for Listener."""
        if self._fd >= 0:
            _ = external_call["close", c_int](self._fd)
            self._fd = -1

    def __deinit__(deinit self):
        """Deinit for Listener."""
        self.close()

    def accept_until(self, deadline_ns: Int) raises -> Optional[Stream]:
        """Call in a task_scope child. None means expiry; cancellation raises.

        Keep the listener open until the call returns. Never unlink the path.

        Args:
            deadline_ns: Absolute monotonic deadline in nanoseconds.

        Returns:
            The Optional[Stream] result of `accept_until`.

        Raises:
            Reported failures include: invalid listener or deadline; Unix accept cancelled; Unix accept failed; Unix accept wait failed.
        """
        if self._fd < 0 or deadline_ns < 0:
            raise Error("invalid listener or deadline")
        while True:
            if external_call["ms_cancelled", Int]():
                raise Error("Unix accept cancelled")
            if loop_deadline_ms(0) >= deadline_ns:
                return None
            var fd = external_call["accept4", c_int](
                self._fd, Int(0), Int(0), _NONBLOCK | _CLOEXEC
            )
            if fd >= 0:
                var stream = Stream(_owned_fd=fd)
                if loop_deadline_ms(0) >= deadline_ns:
                    return None
                return Optional(stream^)
            var err = get_errno()
            if err == ErrNo.EINTR:
                continue
            if err != ErrNo.EAGAIN:  # EWOULDBLOCK is identical on Linux
                raise Error("Unix accept failed")
            var status = external_call["ms_wait_fd_until", Int](
                Int(self._fd), 0, deadline_ns
            )
            if status == -2:
                return None
            if status == 0:
                raise Error("Unix accept cancelled")
            if status != 1:
                raise Error("Unix accept wait failed")
