"""One sequential idle connection for http://127.0.0.1:port/report."""
from moeqio.http_reuse_gate import ReuseResult, read_for_reuse_until
from moeqio.net.loop_client import close_loopback, connect_loopback_until
from moeqio.net.loop_serving import write_all_until


struct OriginRangeSlot(Movable):
    """Origin range slot with _fd, _port."""

    var _fd: Int
    var _port: Int

    def __init__(out self):
        """Initialize OriginRangeSlot using the supplied configuration."""
        self._fd = -1
        self._port = 0

    def __deinit__(deinit self):
        """Deinit for OriginRangeSlot."""
        if self._fd >= 0:
            close_loopback(self._fd)

    def fetch(
        mut self, port: Int, first: Int, last: Int, deadline: Int
    ) raises -> ReuseResult:
        """Fetch for OriginRangeSlot.

        Args:
            port: Port (Int).
            first: First (Int).
            last: Last (Int).
            deadline: Deadline (Int).

        Returns:
            The ReuseResult result of `fetch`.

        Raises:
            Reported failures include: invalid port or byte range; request timed out.
        """
        if not (1 <= port <= 65535 and 0 <= first <= last):
            raise Error("invalid port or byte range")
        var head = String(
            "GET /report HTTP/1.1\r\nHost: 127.0.0.1:",
            port,
            "\r\nRange: bytes=",
            first,
            "-",
            last,
            "\r\n\r\n",
        )
        var wire = List[UInt8]()
        wire.extend(head.as_bytes())

        if self._fd >= 0 and self._port != port:
            close_loopback(self._fd)
            self._fd = -1
        var fd = self._fd
        self._fd = -1
        if fd < 0:
            fd = connect_loopback_until(port, deadline)
        try:
            if not write_all_until(fd, wire, deadline):
                raise Error("request timed out")
            var result = read_for_reuse_until(
                fd, deadline, request_allows_reuse=True
            )
            if result.reusable:
                self._port = port
                self._fd = fd
            return result^
        finally:
            if self._fd < 0:
                close_loopback(fd)
