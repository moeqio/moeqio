"""Blocking Linux TCP connection to ::1; no resolution or fallback."""
from std.ffi import c_int, external_call
from std.sys._libc_errno import ErrNo, get_errno


struct Loopback6(Movable):
    """Loopback6 with _fd."""

    var _fd: c_int

    def __init__(out self, port: Int) raises:
        """Initialize Loopback6 using the supplied configuration.

        Args:
            port: Port (Int).

        Raises:
            Reported failures include: port out of range.
        """
        if port < 1 or port > 65535:
            raise Error("port out of range")
        var fd = external_call["moeqio_connect_loop6", c_int](UInt16(port))
        if fd < 0:
            raise Error(
                String("IPv6 loopback connect failed (errno ", -fd, ")")
            )
        self._fd = fd

    def __deinit__(deinit self):
        """Deinit for Loopback6."""
        _ = external_call["close", c_int](self._fd)

    def write_all[o: Origin](self, src: Span[UInt8, o]) raises:
        """Send all bytes; on error a prefix may already have been sent.

        Parameters:
            o: Origin of the borrowed storage.

        Args:
            src: Src (Span[UInt8, o]).

        Raises:
            Reported failures include: IPv6 loopback send failed.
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
                raise Error("IPv6 loopback send failed")
            offset += n

    def shutdown_write(self) raises:
        """Shutdown write for Loopback6.

        Raises:
            Reported failures include: IPv6 loopback shutdown failed.
        """
        if external_call["shutdown", c_int](self._fd, c_int(1)) != 0:  # SHUT_WR
            raise Error("IPv6 loopback shutdown failed")

    def read_some[o: MutOrigin](self, dst: Span[UInt8, o]) raises -> Int:
        """Fill a prefix of a nonempty buffer. Zero means peer EOF.

        Parameters:
            o: Origin of the borrowed storage.

        Args:
            dst: Dst (Span[UInt8, o]).

        Returns:
            The Int result of `read_some`.

        Raises:
            Reported failures include: empty receive buffer; IPv6 loopback receive failed.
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
                raise Error("IPv6 loopback receive failed")
