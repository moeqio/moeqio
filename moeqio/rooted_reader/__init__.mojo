"""Rooted reader: RegularReader, TrustedRoot."""

from std.ffi import external_call


@fieldwise_init
struct _OpenedRegular(Movable):
    var fd: Int32


struct RegularReader(Movable):
    """Regular reader with _fd."""

    var _fd: Int32

    @staticmethod
    def _adopt(fd: Int32) raises -> Self:
        if fd < 0:
            raise Error("open failed")
        return Self(_OpenedRegular(fd))

    def __init__(out self, opened: _OpenedRegular):
        """Initialize RegularReader using the supplied configuration.

        Args:
            opened: Opened (_OpenedRegular).
        """
        self._fd = opened.fd

    def __deinit__(deinit self):
        """Deinit for RegularReader."""
        if self._fd >= 0:
            _ = external_call["close", Int32](self._fd)

    def read(self, mut buf: List[UInt8], capacity: Int) raises -> Int:
        """Read for RegularReader.

        Args:
            buf: Buf (List[UInt8]).
            capacity: Maximum number of slots.

        Returns:
            The Int result of `read`.

        Raises:
            Reported failures include: invalid read capacity.
        """
        if capacity < 0 or capacity > len(buf):
            raise Error("invalid read capacity")
        return external_call["rooted_read_chunk", Int](
            self._fd, buf.unsafe_ptr(), UInt(capacity)
        )

    def close(mut self) raises:
        """Close for RegularReader.

        Raises:
            Reported failures include: close failed.
        """
        var fd = self._fd
        self._fd = -1
        if external_call["close", Int32](fd) != 0:
            raise Error("close failed")


struct TrustedRoot(Movable):
    """Trusted root with _fd."""

    var _fd: Int32

    def __init__(out self, path: String) raises:
        """Initialize TrustedRoot using the supplied configuration.

        Args:
            path: Path to use.

        Raises:
            Reported failures include: invalid directory name; directory open failed.
        """
        if "\0" in path:
            raise Error("invalid directory name")
        var z = path + "\0"
        var fd = external_call["rooted_directory", Int32](
            z.as_bytes().unsafe_ptr()
        )
        if fd < 0:
            raise Error("directory open failed")
        self._fd = fd

    def __deinit__(deinit self):
        """Deinit for TrustedRoot."""
        _ = external_call["close", Int32](self._fd)

    def open_regular(self, name: String) raises -> RegularReader:
        """Open regular for TrustedRoot.

        Args:
            name: Name (String).

        Returns:
            The RegularReader result of `open_regular`.

        Raises:
            Reported failures include: invalid file name.
        """
        if "\0" in name:
            raise Error("invalid file name")
        var z = name + "\0"
        return RegularReader._adopt(
            external_call["rooted_regular", Int32](
                self._fd, z.as_bytes().unsafe_ptr()
            )
        )
