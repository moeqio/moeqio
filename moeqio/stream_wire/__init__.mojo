"""Owned HTTP/1.1 response pieces for a single ordered writer."""


def _bytes(s: String) -> List[UInt8]:
    var result = List[UInt8]()
    for b in s.as_bytes():
        result.append(b)
    return result^


def _validate(value: String) raises:
    for b in value.as_bytes():
        if (b < 32 and b != 9) or b == 127:
            raise Error("invalid field value")


def _token(b: UInt8) -> Bool:
    if 48 <= b <= 57 or 65 <= b <= 90 or 97 <= b <= 122:
        return True
    var punctuation = String("!#$%&'*+-.^_`|~")
    for c in punctuation.as_bytes():
        if b == c:
            return True
    return False


struct StreamingResponse(Movable):
    """One HTTP/1.1 final response; serialize each piece before requesting more."""

    var _fields: String
    var _body: Bool
    var _committed: Bool
    var _closed: Bool

    def __init__(out self, content_type: String = "application/octet-stream", status: Int = 200, head_only: Bool = False, version: String = "HTTP/1.1", close: Bool = False) raises:
        """Prepare a response without committing.

        Args:
            content_type: Media type, e.g. text/event-stream.
            status: Final status, 200 through 599.
            head_only: True for HEAD requests.
            version: Request protocol; HTTP/1.0 is unsupported.
            close: Advertise connection closure after this message.

        Raises:
            Invalid media field, protocol or status.
        """
        if version != "HTTP/1.1":
            raise Error("streaming requires HTTP/1.1")
        if status < 200 or status > 599:
            raise Error("expected final response status")
        _validate(content_type)
        if not content_type.strip():
            raise Error("missing content type")
        var reason = String()
        if status == 200:
            reason = "OK"
        elif status == 204:
            reason = "No Content"
        elif status == 205:
            reason = "Reset Content"
        elif status == 304:
            reason = "Not Modified"
        self._fields = String("HTTP/1.1 ") + String(status) + " " + reason + "\r\nContent-Type: " + content_type + "\r\nCache-Control: no-store\r\n"
        if close:
            self._fields += "Connection: close\r\n"
        if status == 205:
            self._fields += "Content-Length: 0\r\n"
        self._body = not head_only and status != 204 and status != 205 and status != 304
        self._committed = False
        self._closed = False

    def add_header(mut self, name: String, value: String) raises:
        """Append a validated field before head().

        Args:
            name: HTTP token.
            value: Field value without line breaks.

        Raises:
            Invalid or reserved header, or response already started or closed.
        """
        if self._committed or self._closed:
            raise Error("response no longer configurable")
        if not name:
            raise Error("empty header name")
        for b in name.as_bytes():
            if not _token(b):
                raise Error("invalid header name")
        var key = name.lower()
        if (key == "content-length" or key == "transfer-encoding" or key == "trailer"
            or key == "connection" or key == "upgrade" or key == "keep-alive"
            or key == "te" or key == "proxy-connection" or key == "content-type"
            or key == "cache-control"):
            raise Error("reserved stream header")
        _validate(value)
        self._fields += name + ": " + value + "\r\n"

    def has_body(self) -> Bool:
        """Check before starting a producer.

        Returns:
            False for HEAD, 204, 205 and 304.
        """
        return self._body

    def head(mut self) raises -> List[UInt8]:
        """Commit at handoff, before any potentially partial write.

        Returns:
            Owned status and headers with a blank line.

        Raises:
            Already committed or aborted.
        """
        if self._committed or self._closed:
            raise Error("cannot restart response")
        self._committed = True
        if self._body:
            self._fields += "Transfer-Encoding: chunked\r\n"
        return _bytes(self._fields + "\r\n")

    def abort(mut self) -> Bool:
        """Stop without a terminator, including on partial writes.

        Returns:
            True means close the connection; False permits a fresh error response.
        """
        self._closed = True
        return self._committed

    def _require_open(self) raises:
        if not self._committed or self._closed:
            raise Error("stream is not open")

    def chunk(mut self, data: List[UInt8]) raises -> List[UInt8]:
        """Frame one producer item.

        Args:
            data: Borrowed bytes, copied into the output.

        Returns:
            An independent chunk or no bytes for an empty item.

        Raises:
            Stream is not open.
        """
        self._require_open()
        var result = List[UInt8]()
        var n = len(data)
        if not self._body or n == 0:
            return result^
        var digits = String("0123456789abcdef")
        var shift = 0
        while (n >> shift) > 15:
            shift += 4
        while shift >= 0:
            result.append(digits.as_bytes()[(n >> shift) & 15])
            shift -= 4
        result.append(13)
        result.append(10)
        for b in data:
            result.append(b)
        result.append(13)
        result.append(10)
        return result^

    def end(mut self) raises -> List[UInt8]:
        """Finish successfully.

        Returns:
            Last chunk and empty trailer section.

        Raises:
            Stream is not open.
        """
        self._require_open()
        self._closed = True
        if not self._body:
            return List[UInt8]()
        return _bytes("0\r\n\r\n")