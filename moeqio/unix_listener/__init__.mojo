"""Blocking Linux filesystem Unix listener. The caller owns the pathname by default."""
from std.ffi import c_int, external_call
from std.sys._libc_errno import ErrNo, get_errno


struct UnixListener(Movable):
    """Unix listener with _fd, _path, _entry."""

    var _fd: c_int

    var _path: String
    var _entry: c_int

    def __init__(
        out self, var path: String, *, cleanup_path: Bool = False
    ) raises:
        """Initialize UnixListener using the supplied configuration.

        Args:
            path: Path to use transferred to the callee.
            cleanup_path: Cleanup path (Bool). Defaults to False.

        Raises:
            Propagates errors from the underlying unix listener operations.
        """
        var entry = c_int(-1)
        var fd: c_int
        if cleanup_path:
            fd = external_call["moeqio_unix_listen_owned", c_int](
                path.as_bytes().unsafe_ptr(),
                UInt(path.byte_length()),
                Pointer(to=entry),
            )
        else:
            fd = external_call["moeqio_unix_listen", c_int](
                path.as_bytes().unsafe_ptr(), UInt(path.byte_length())
            )
        if fd < 0:
            raise Error(String("Unix listen failed (errno ", -fd, ")"))
        self._fd = fd
        self._entry = entry
        self._path = path^ if cleanup_path else String()

    def close(mut self):
        """Stop admission and release the owned name if it is unchanged."""
        if self._fd >= 0:
            _ = external_call["close", c_int](self._fd)
            self._fd = -1
            if self._entry >= 0:
                external_call["moeqio_unix_release_name", NoneType](
                    self._path.as_bytes().unsafe_ptr(),
                    UInt(self._path.byte_length()),
                    self._entry,
                )
                self._entry = -1

    def __deinit__(deinit self):
        """Deinit for UnixListener."""
        self.close()

    def accept(self) raises -> AcceptedStream:
        """Accept for UnixListener.

        Returns:
            The AcceptedStream result of `accept`.

        Raises:
            Reported failures include: Unix accept failed.
        """
        while True:
            var fd = external_call["accept4", c_int](
                self._fd, Int(0), Int(0), c_int(0x80000)  # Linux SOCK_CLOEXEC
            )
            if fd >= 0:
                return AcceptedStream(_owned_fd=fd)
            if get_errno() != ErrNo.EINTR:
                raise Error("Unix accept failed")


struct AcceptedStream(Movable):
    """Accepted stream with _fd."""

    var _fd: c_int

    def __init__(out self, *, _owned_fd: c_int):
        """Initialize AcceptedStream using the supplied configuration.

        Args:
            _owned_fd: Owned fd (c_int).
        """
        self._fd = _owned_fd

    def __deinit__(deinit self):
        """Deinit for AcceptedStream."""
        _ = external_call["close", c_int](self._fd)

    def write_all[o: Origin](self, src: Span[UInt8, o]) raises:
        """Send all bytes; on error a prefix may already have been sent.

        Parameters:
            o: Origin of the borrowed storage.

        Args:
            src: Src (Span[UInt8, o]).

        Raises:
            Reported failures include: local stream send failed.
        """
        var offset = 0
        while offset < len(src):
            var n = external_call["send", Int](
                self._fd,
                src[offset:].unsafe_ptr(),
                len(src) - offset,
                c_int(0x4000),  # Linux MSG_NOSIGNAL
            )
            if n < 0 and get_errno() == ErrNo.EINTR:
                continue
            if n <= 0:
                raise Error("local stream send failed")
            offset += n

    def shutdown_write(self) raises:
        """Shutdown write for AcceptedStream.

        Raises:
            Reported failures include: local stream shutdown failed.
        """
        if external_call["shutdown", c_int](self._fd, c_int(1)) != 0:  # SHUT_WR
            raise Error("local stream shutdown failed")

    def read_some[o: MutOrigin](self, dst: Span[UInt8, o]) raises -> Int:
        """Fill a prefix of a nonempty buffer. Zero means peer EOF.

        Parameters:
            o: Origin of the borrowed storage.

        Args:
            dst: Dst (Span[UInt8, o]).

        Returns:
            The Int result of `read_some`.

        Raises:
            Reported failures include: empty receive buffer; local stream receive failed.
        """
        if not len(dst):
            raise Error("empty receive buffer")
        while True:
            var n = external_call["recv", Int](
                self._fd, dst.unsafe_ptr(), len(dst), c_int(0)
            )
            if n >= 0:
                return n
            if get_errno() != ErrNo.EINTR:
                raise Error("local stream receive failed")
