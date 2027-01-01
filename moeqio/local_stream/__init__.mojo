"""Blocking Linux stream client for filesystem Unix socket paths."""
from std.ffi import c_int, external_call
from std.sys._libc_errno import ErrNo, get_errno


@fieldwise_init
struct PeerCredentials(Copyable, Movable):
    """Peer credentials with pid, uid, gid."""

    var pid: Int32
    """Pid for PeerCredentials."""
    var uid: UInt32
    """Uid for PeerCredentials."""
    var gid: UInt32
    """Gid for PeerCredentials."""


struct LocalStream(Movable):
    """Local stream with _fd."""

    var _fd: c_int

    def __init__(out self, path: String) raises:
        """Initialize LocalStream using the supplied configuration.

        Args:
            path: Path to use.

        Raises:
            Propagates errors from the underlying local stream operations.
        """
        var fd = external_call["moeqio_local_stream_connect", c_int](
            path.as_bytes().unsafe_ptr(), UInt(path.byte_length())
        )
        if fd < 0:
            raise Error(String("local stream connect failed (errno ", -fd, ")"))
        self._fd = fd

    def __deinit__(deinit self):
        """Deinit for LocalStream."""
        _ = external_call["close", c_int](self._fd)

    def peer_credentials(self) raises -> PeerCredentials:
        """Read Linux's credential snapshot for the connected peer.

        Returns:
            The PeerCredentials result of `peer_credentials`.

        Raises:
            Propagates errors from the underlying local stream operations.
        """
        var peer = PeerCredentials(0, 0, 0)
        var status = external_call[
            "moeqio_local_stream_peer_credentials", c_int
        ](
            self._fd,
            Pointer(to=peer.pid),
            Pointer(to=peer.uid),
            Pointer(to=peer.gid),
        )
        if status != 0:
            raise Error(
                String(
                    "local stream peer credentials failed (errno ", -status, ")"
                )
            )
        return peer^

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
        """Shutdown write for LocalStream.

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
