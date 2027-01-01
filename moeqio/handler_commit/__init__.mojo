"""One close-delimited HTTP/1.1 report response on an owned byte stream."""

from moeqio.unix_listener import AcceptedStream


struct ResponseWriter(Movable):
    """Response writer with _stream, _headers, _status, _closed."""

    var _stream: AcceptedStream
    var _headers: Dict[String, String]
    var _status: Int
    var _closed: Bool

    def __init__(out self, var stream: AcceptedStream):
        """Initialize ResponseWriter using the supplied configuration.

        Args:
            stream: Stream (AcceptedStream) transferred to the callee.
        """
        self._stream = stream^
        self._headers = Dict[String, String]()
        self._status = 0
        self._closed = False

    def set_header(mut self, name: String, value: String) raises:
        """Replace one ordinary field before commitment. Late changes do nothing.

        Args:
            name: Name (String).
            value: Value (String).

        Raises:
            Reported failures include: empty header name; invalid header name; invalid header value; response framing is owned by writer.
        """
        if self._status:
            return
        if not name:
            raise Error("empty header name")
        for b in name.as_bytes():
            if not (
                65 <= Int(b) <= 90
                or 97 <= Int(b) <= 122
                or 48 <= Int(b) <= 57
                or b in String("!#$%&'*+-.^_`|~").as_bytes()
            ):
                raise Error("invalid header name")
        for b in value.as_bytes():
            if (b < 32 and b != 9) or b == 127:
                raise Error("invalid header value")
        var key = name.lower()
        if key in (
            "content-length",
            "connection",
            "transfer-encoding",
            "trailer",
            "upgrade",
        ):
            raise Error("response framing is owned by writer")
        self._headers[key] = value.copy()

    def write_status(mut self, code: Int) raises:
        """Write status for ResponseWriter.

        Args:
            code: Code (Int).

        Raises:
            Reported failures include: response writer is closed; expected final response status.
        """
        if self._closed:
            raise Error("response writer is closed")
        if self._status:
            return
        if code < 200 or code > 599:
            raise Error("expected final response status")
        var head = String("HTTP/1.1 ", code, " \r\nConnection: close\r\n")
        for key in self._headers.keys():
            head += String(key, ": ", self._headers[key], "\r\n")
        head += "\r\n"
        self._status = code
        self._send(head.as_bytes())

    def _send(mut self, src: Span[UInt8, _]) raises:
        # On error a prefix can be on the wire. Never allow a retry.
        self._closed = True
        self._stream.write_all(src)
        self._closed = False

    def write(mut self, src: Span[UInt8, _]) raises:
        """Write for ResponseWriter.

        Args:
            src: Src (Span[UInt8, _]).

        Raises:
            Reported failures include: status forbids a response body.
        """
        self.write_status(200)
        if src and self._status in (204, 205, 304):
            raise Error("status forbids a response body")
        self._send(src)

    def finish(mut self) raises:
        """Commit even an empty response. Drop the writer to close its stream.

        Raises:
            Propagates errors from the underlying handler commit operations.
        """
        self.write_status(200)
        self._closed = True
