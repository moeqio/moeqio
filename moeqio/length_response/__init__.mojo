"""One fixed-length HTTP/1.1 body-bearing response on an owned byte stream."""

from moeqio.unix_listener import AcceptedStream


struct LengthResponseWriter(Movable):
    """Length response writer with _stream, _headers, _status, _closed, _remaining.
    """

    var _stream: AcceptedStream
    var _headers: Dict[String, String]
    var _status: Int
    var _closed: Bool

    var _remaining: Int

    def __init__(out self, var stream: AcceptedStream, length: Int) raises:
        """Initialize LengthResponseWriter using the supplied configuration.

        Args:
            stream: Stream (AcceptedStream) transferred to the callee.
            length: Length (Int).

        Raises:
            Reported failures include: negative response length.
        """
        if length < 0:
            raise Error("negative response length")
        self._remaining = length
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
        """Write status for LengthResponseWriter.

        Args:
            code: Code (Int).

        Raises:
            Reported failures include: response writer is closed; expected final response status; expected body-bearing response status.
        """
        if self._closed:
            raise Error("response writer is closed")
        if self._status:
            return
        if code < 200 or code > 599:
            raise Error("expected final response status")
        if code in (204, 205, 304):
            raise Error("expected body-bearing response status")
        var head = String("HTTP/1.1 ", code, " \r\nConnection: close\r\n")
        head += String("content-length: ", self._remaining, "\r\n")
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
        """Write for LengthResponseWriter.

        Args:
            src: Src (Span[UInt8, _]).

        Raises:
            Reported failures include: response writer is closed; body exceeds declared length.
        """
        if self._closed:
            raise Error("response writer is closed")
        if len(src) > self._remaining:
            raise Error("body exceeds declared length")
        self.write_status(200)
        self._send(src)
        self._remaining -= len(src)

    def finish(mut self) raises:
        """End the write side; an incomplete body cannot be resumed.

        Raises:
            Reported failures include: body shorter than declared length.
        """
        self.write_status(200)
        self._closed = True
        self._stream.shutdown_write()
        if self._remaining:
            raise Error("body shorter than declared length")
