"""Http chunk writer: ChunkWriter."""

from std.io import FileHandle
from std.sys import size_of


struct ChunkWriter(Movable):
    """Emit one RFC 9112 body (no headers or trailers) to an owned stream.

    Limit counts payload bytes. Over-budget input emits nothing and can be
    replaced; an I/O error may leave a partial frame and forbids any retry.
    Dropping the writer does not finish an incomplete body.
    """

    var _out: FileHandle
    var _remaining: Int
    var _closed: Bool

    def __init__(out self, var stream: FileHandle, limit: Int) raises:
        """Initialize ChunkWriter using the supplied configuration.

        Args:
            stream: Stream (FileHandle) transferred to the callee.
            limit: Upper bound for the operation.

        Raises:
            Reported failures include: negative chunk body limit.
        """
        if limit < 0:
            raise Error("negative chunk body limit")
        self._out = stream^
        self._remaining = limit
        self._closed = False

    def write(mut self, data: Span[UInt8, _]) raises:
        """Write for ChunkWriter.

        Args:
            data: Data (Span[UInt8, _]).

        Raises:
            Reported failures include: chunk writer is closed; chunk body limit exceeded.
        """
        if self._closed:
            raise Error("chunk writer is closed")
        var size = len(data)
        if size > self._remaining:
            raise Error("chunk body limit exceeded")
        if size == 0:
            return
        var digits = String("0123456789abcdef")
        var line = List[UInt8](length=2 * size_of[Int]() + 2, fill=13)
        line[len(line) - 1] = 10
        var i = len(line) - 2
        var n = size
        while n:
            i -= 1
            line[i] = digits.as_bytes()[n & 15]
            n >>= 4
        self._closed = True
        self._out.write_all(Span(line)[i:])
        self._out.write_all(data)
        self._out.write_all(String("\r\n").as_bytes())
        self._remaining -= size
        self._closed = False

    def finish(mut self) raises:
        """Finish for ChunkWriter.

        Raises:
            Reported failures include: chunk writer is closed.
        """
        if self._closed:
            raise Error("chunk writer is closed")
        self._closed = True
        self._out.write_all(String("0\r\n\r\n").as_bytes())
