"""Bounded, single-request HTTP/1.1 wire subset. No socket or router dependencies."""


@fieldwise_init
struct WireRequest(Movable):
    """Wire request with method, target, headers, header_bytes, body."""

    var method: String
    """Method for WireRequest."""
    var target: String
    """Target for WireRequest."""
    var headers: Dict[String, String]
    """Headers for WireRequest."""
    var header_bytes: Int
    """Header bytes for WireRequest."""
    var body: List[UInt8]
    """Body for WireRequest."""


def _decimal(value: String, limit: Int) raises -> Int:
    if not value:
        raise Error("empty Content-Length")
    var n = 0
    for byte in value.as_bytes():
        var digit = Int(byte) - 48
        if digit < 0 or digit > 9:
            raise Error("invalid Content-Length")
        if digit > limit or n > (limit - digit) // 10:
            raise Error("body limit exceeded")
        n = n * 10 + digit
    return n


struct RequestDecoder(Movable):
    """Request decoder with _allow_server_options, _max_head, _max_body, _req, _line, _cr.
    """

    var _allow_server_options: Bool
    var _max_head: Int
    var _max_body: Int
    var _req: WireRequest
    var _line: List[UInt8]
    var _cr: Bool
    var _in_body: Bool
    var _length: Int
    var _failed: Bool

    def __init__(
        out self,
        max_header_bytes: Int,
        max_body_bytes: Int,
        *,
        allow_server_options: Bool = True,
    ) raises:
        """Initialize RequestDecoder using the supplied configuration.

        Args:
            max_header_bytes: Max header bytes (Int).
            max_body_bytes: Max body bytes (Int).
            allow_server_options: Allow server options (Bool). Defaults to True.

        Raises:
            Reported failures include: invalid wire limits.
        """
        if max_header_bytes <= 0 or max_body_bytes < 0:
            raise Error("invalid wire limits")
        self._allow_server_options = allow_server_options
        self._max_head = max_header_bytes
        self._max_body = max_body_bytes
        self._req = WireRequest(
            "", "", Dict[String, String](), 0, List[UInt8]()
        )
        self._line = List[UInt8]()
        self._cr = False
        self._in_body = False
        self._length = 0
        self._failed = False

    def _end_line(mut self) raises:
        var line = String(from_utf8=self._line)
        self._line.clear()
        if not self._req.method:
            var parts = line.split(" ")
            if (
                len(parts) != 3
                or String(parts[2]) != "HTTP/1.1"
                or not parts[0]
            ):
                raise Error("invalid request line")
            for b in parts[0].as_bytes():
                if b < 65 or b > 90:
                    raise Error("expected uppercase ASCII method")
            var server_options = (
                self._allow_server_options
                and parts[0] == "OPTIONS"
                and parts[1] == "*"
            )
            if not server_options:
                if (
                    not parts[1].startswith("/")
                    or "#" in parts[1]
                    or "\t" in parts[1]
                ):
                    raise Error("expected origin-form target")
            self._req.method = String(parts[0])
            self._req.target = String(parts[1])
            return
        if not line:
            if "host" not in self._req.headers or not self._req.headers["host"]:
                raise Error("missing Host")
            self._in_body = True
            return
        var i = line.find(":").or_else(-1)
        if i <= 0:
            raise Error("invalid header line")
        var name = String(line[byte=:i]).lower()
        for b in name.as_bytes():
            if not (97 <= Int(b) <= 122 or 48 <= Int(b) <= 57 or b == 45):
                raise Error("unsupported header name")
        if name in self._req.headers:
            raise Error("duplicate header")
        if (
            name == "transfer-encoding"
            or name == "trailer"
            or name == "upgrade"
            or name == "expect"
        ):
            raise Error("unsupported HTTP framing or handshake")
        var value = String(line[byte = i + 1 :]).strip()
        if name == "content-length":
            self._length = _decimal(String(value), self._max_body)
        self._req.headers[name^] = String(value)

    def feed(mut self, chunk: Span[UInt8, _]) raises -> Bool:
        """Return true at exact completion. Any error permanently invalidates self.

        Args:
            chunk: Chunk (Span[UInt8, _]).

        Returns:
            The Bool result of `feed`.

        Raises:
            Reported failures include: decoder already failed; trailing bytes not supported; header limit exceeded; expected LF; invalid header byte.
        """
        if self._failed:
            raise Error("decoder already failed")
        self._failed = True
        for i in range(len(chunk)):
            if self._in_body:
                var count = len(chunk) - i
                if count > self._length - len(self._req.body):
                    raise Error("trailing bytes not supported")
                # Grow from received bytes, even when headers split the first block.
                var needed = len(self._req.body) + count
                var capacity = max(1, self._req.body.capacity())
                if needed > self._req.body.capacity():
                    while capacity < needed:
                        capacity += min(capacity, self._length - capacity)
                    self._req.body.reserve(capacity)
                self._req.body.extend(chunk[i:])
                break
            var b = chunk[i]
            if self._req.header_bytes == self._max_head:
                raise Error("header limit exceeded")
            self._req.header_bytes += 1
            if self._cr:
                if b != 10:
                    raise Error("expected LF")
                self._cr = False
                self._end_line()
            elif b == 13:
                self._cr = True
            elif b == 9 or 32 <= Int(b) <= 126:
                self._line.append(b)
            else:
                raise Error("invalid header byte")
        self._failed = False
        return self._in_body and len(self._req.body) == self._length

    def finish(var self) raises -> WireRequest:
        """Consume the decoder; fail on EOF before the full body.

        Returns:
            The WireRequest result of `finish`.

        Raises:
            Reported failures include: failed or truncated request.
        """
        if (
            self._failed
            or not self._in_body
            or len(self._req.body) != self._length
        ):
            raise Error("failed or truncated request")
        var result = self._req^
        self._req = WireRequest(
            "", "", Dict[String, String](), 0, List[UInt8]()
        )
        return result^


def append_response_field(
    mut wire: List[UInt8], name: String, value: String
) raises:
    """Append one validated field line to an unfinished response head.

    Args:
        wire: Wire (List[UInt8]).
        name: Name (String).
        value: Value (String).

    Raises:
        Reported failures include: response framing field is encoder-owned; empty response field name; invalid response field name; invalid response field value.
    """
    var lower = name.lower()
    if (
        lower == "content-length"
        or lower == "transfer-encoding"
        or lower == "connection"
        or lower == "trailer"
    ):
        raise Error("response framing field is encoder-owned")
    if not name:
        raise Error("empty response field name")
    for b in name.as_bytes():
        if not (
            65 <= Int(b) <= 90
            or 97 <= Int(b) <= 122
            or 48 <= Int(b) <= 57
            or b in String("!#$%&'*+-.^_`|~").as_bytes()
        ):
            raise Error("invalid response field name")
    for b in value.as_bytes():
        if (b < 32 and b != 9) or b == 127:
            raise Error("invalid response field value")
    for b in String(name, ": ", value, "\r\n").as_bytes():
        wire.append(b)


def encode_response(
    status: Int, body: List[UInt8], max_body_bytes: Int, head_only: Bool = False
) raises -> List[UInt8]:
    """Encode one final response for a connection that will close.

    Args:
        status: Status (Int).
        body: Body (List[UInt8]).
        max_body_bytes: Max body bytes (Int).
        head_only: Head only (Bool). Defaults to False.

    Returns:
        The List[UInt8] result of `encode_response`.

    Raises:
        Reported failures include: expected a final status; status requires an empty body; response body limit exceeded.
    """
    if status < 200 or status > 599:
        raise Error("expected a final status")
    if (status == 204 or status == 205 or status == 304) and len(body) != 0:
        raise Error("status requires an empty body")
    if len(body) > max_body_bytes:
        raise Error("response body limit exceeded")
    var header = String("HTTP/1.1 ", status, " \r\n")
    if status != 204 and status != 304:
        header += String("Content-Length: ", len(body), "\r\n")
    header += "Connection: close\r\n\r\n"
    var result = List[UInt8]()
    for b in header.as_bytes():
        result.append(b)
    if not head_only:
        for b in body:
            result.append(b)
    return result^