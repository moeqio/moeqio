"""Incremental decoder for one bounded, final HTTP/1.1 response."""
from ._http_chunked import _ChunkDecoder
from .http_close_body import CloseBodyDecoder
from .http_wire import _decimal


@fieldwise_init
struct WireResponse(Movable):
    """Wire response with status, headers, body."""

    var status: Int
    """Status for WireResponse."""
    var headers: Dict[String, String]
    """Headers for WireResponse."""
    var body: List[UInt8]
    """Body for WireResponse."""


struct ResponseReader(Movable):
    """Response reader with _head_limit, _body_limit, _allow_chunked, _allow_close, _close, _saw_eof.
    """

    var _head_limit: Int
    var _body_limit: Int
    var _allow_chunked: Bool
    var _allow_close: Bool
    var _close: Optional[CloseBodyDecoder]
    var _saw_eof: Bool
    var _chunked: Bool
    var _decoder: _ChunkDecoder
    var _head_only: Bool
    var _head: List[UInt8]
    var _length: Int  # -1 until the entire header section is parsed
    var _failed: Bool
    var _response: WireResponse

    def __init__(
        out self,
        max_header_bytes: Int,
        max_body_bytes: Int,
        head_only: Bool = False,
        allow_chunked: Bool = False,
        allow_close: Bool = False,
    ) raises:
        """Initialize ResponseReader using the supplied configuration.

        Args:
            max_header_bytes: Max header bytes (Int).
            max_body_bytes: Max body bytes (Int).
            head_only: Head only (Bool). Defaults to False.
            allow_chunked: Allow chunked (Bool). Defaults to False.
            allow_close: Allow close (Bool). Defaults to False.

        Raises:
            Reported failures include: invalid response limits.
        """
        if max_header_bytes <= 0 or max_body_bytes < 0:
            raise Error("invalid response limits")
        self._head_limit = max_header_bytes
        self._body_limit = max_body_bytes
        self._allow_chunked = allow_chunked
        self._allow_close = allow_close
        self._close = None
        self._saw_eof = False
        self._chunked = False
        self._decoder = _ChunkDecoder()
        self._head_only = head_only
        self._head = List[UInt8]()
        self._length = -1
        self._failed = False
        self._response = WireResponse(0, {}, [])

    def _parse_head(mut self) raises:
        var text = String(from_utf8=self._head)
        var lines = text.split("\r\n")
        var status_line = lines[0]
        if (
            not status_line.startswith("HTTP/1.1 ")
            or len(status_line.as_bytes()) < 13
            or status_line.as_bytes()[12] != 32
        ):
            raise Error("invalid status line")
        var status = 0
        for b in status_line.as_bytes()[9:12]:
            if b < 48 or b > 57:
                raise Error("invalid status line")
            status = status * 10 + Int(b) - 48
        if status < 200 or status > 599:
            raise Error("expected final status 200..599")
        self._response.status = status
        for idx in range(1, len(lines) - 2):
            var line = lines[idx]
            var i = line.find(":").or_else(-1)
            if i <= 0:
                raise Error("invalid header")
            var name = String(line[byte=:i]).lower()
            for b in name.as_bytes():
                if not (97 <= Int(b) <= 122 or 48 <= Int(b) <= 57 or b == 45):
                    raise Error("unsupported header name")
            if name in self._response.headers:
                raise Error("duplicate header")
            if (
                (name == "transfer-encoding" and not self._allow_chunked)
                or name == "trailer"
                or name == "upgrade"
            ):
                raise Error("unsupported framing")
            self._response.headers[name^] = String(line[byte = i + 1 :].strip())
        var no_body = self._head_only or status == 204 or status == 304
        if "transfer-encoding" in self._response.headers:
            if (
                no_body
                or "content-length" in self._response.headers
                or self._response.headers["transfer-encoding"].lower()
                != "chunked"
            ):
                raise Error("unsupported or conflicting Transfer-Encoding")
            self._chunked = True
            if status == 205:
                self._body_limit = 0
            return
        if "content-length" not in self._response.headers:
            if not no_body:
                if not self._allow_close:
                    raise Error("missing Content-Length")
                self._close = CloseBodyDecoder(
                    0 if status == 205 else self._body_limit
                )
                return
            self._length = 0
            return
        if status == 204:
            raise Error("204 forbids Content-Length")
        var limit = Int.max if no_body else self._body_limit
        var declared = _decimal(self._response.headers["content-length"], limit)
        if status == 205 and declared != 0:
            raise Error("205 requires zero length")
        self._length = 0 if no_body else declared

    def feed(mut self, data: Span[UInt8, _]) raises -> Bool:
        """True at exact completion; a later non-empty chunk is an error.

        Args:
            data: Data (Span[UInt8, _]).

        Returns:
            The Bool result of `feed`.

        Raises:
            Reported failures include: reader already failed; bytes after EOF; trailing bytes; header limit exceeded; invalid line ending.
        """
        if self._failed:
            raise Error("reader already failed")
        self._failed = True
        if self._saw_eof and len(data) != 0:
            raise Error("bytes after EOF")
        for i in range(len(data)):
            if self._close:
                _ = self._close.value().feed(data[i:])
                break
            var b = data[i]
            if self._chunked:
                self._decoder.feed(b, self._response.body, self._body_limit)
                continue
            if self._length >= 0:
                if len(self._response.body) == self._length:
                    raise Error("trailing bytes")
                self._response.body.append(b)
                continue
            var n = len(self._head)
            if n == self._head_limit:
                raise Error("header limit exceeded")
            var after_cr = n > 0 and self._head[n - 1] == 13
            if after_cr != (b == 10):
                raise Error("invalid line ending")
            if b != 9 and b != 10 and b != 13 and not (32 <= Int(b) <= 126):
                raise Error("invalid header byte")
            self._head.append(b)
            if b == 10 and n >= 3 and self._head[n - 2] == 10:
                self._parse_head()
                self._head.clear()
        self._failed = False
        return self._complete()

    def is_no_content(self) -> Bool:
        """Is no content for ResponseReader.

        Returns:
            The Bool result of `is_no_content`.
        """
        return self._response.status == 204

    def eof(mut self) raises:
        """Signal clean transport EOF, never an empty read buffer or timeout.

        Raises:
            Reported failures include: reader already failed; truncated response.
        """
        if self._failed:
            raise Error("reader already failed")
        if self._close:
            self._close.value().eof()
        self._saw_eof = True
        if not self._complete():
            self._failed = True
            raise Error("truncated response")

    def _complete(self) -> Bool:
        if self._close:
            return self._saw_eof
        if self._chunked:
            return self._decoder.phase == _ChunkDecoder.DONE
        return self._length == len(self._response.body)

    def finish(var self) raises -> WireResponse:
        """Finish for ResponseReader.

        Returns:
            The WireResponse result of `finish`.

        Raises:
            Reported failures include: reader already failed; truncated response.
        """
        if self._failed:
            raise Error("reader already failed")
        if not self._complete():
            raise Error("truncated response")
        if self._close:
            var decoder = self._close.take()
            self._response.body = decoder^.finish()
        var result = self._response^
        self._response = WireResponse(0, {}, [])
        return result^