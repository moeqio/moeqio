"""Synchronous Linux HTTP/1.1 event relay. Link https_sse.c and libcurl >= 7.88."""
from std.ffi import c_int, external_call


@fieldwise_init
struct _Stream(Movable):
    var curl: Int
    var fd: c_int
    var deadline: Int
    var committed: Bool
    var tail: UInt32


comptime _P = Pointer[_Stream, MutUntrackedOrigin]
comptime _Bytes = Pointer[UInt8, MutUntrackedOrigin]


def _now() -> Int:
    return external_call["mq_clock_ms", Int]()


def _put(p: _P, addr: Int, n: Int) -> Bool:
    """Drain one borrow before libcurl may supply the next body block."""
    var sent = 0
    while sent < n:
        var left = p[].deadline - _now()
        if left <= 0:
            return False
        var k = external_call["mq_send", Int](p[].fd, addr + sent, n - sent)
        if k > 0:
            sent += k
            continue
        if k == 0:
            return False
        var err = external_call["__errno_location", Pointer[c_int, MutUntrackedOrigin]]()[]
        if err == 4:
            continue
        if err != 11 or external_call["mq_socket_poll", c_int](p[].fd, c_int(1), c_int(left)) <= 0:
            return False
    return True


def _text(p: _P, text: String) -> Bool:
    return _put(p, Int(text.as_bytes().unsafe_ptr()), len(text.as_bytes()))


def _begin(p: _P) -> Bool:
    """Reserve the response before even a partial header can escape."""
    if p[].committed:
        return True
    if external_call["mq_response_code", Int](p[].curl) != 200:
        return False
    var media = external_call["mq_content_type", Int](p[].curl)
    var expected: StaticString = "text/event-stream"
    if not media or external_call["strncasecmp", c_int](media, expected.unsafe_ptr(), Int(17)):
        return False
    var end = _Bytes(unsafe_from_address=media)[unsafe_offset=17]
    if end != 0 and end != 59:
        return False
    p[].committed = True
    return _text(p, "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n")


def _body(data: Int, size: Int, count: Int, ctx: Int) abi("C") -> Int:
    var p = _P(unsafe_from_address=ctx)
    var n = size * count
    if n <= 0 or not _begin(p):
        return 0
    var line = String("\r\n")
    var digits = String("0123456789abcdef")
    var left = n
    while left > 0:
        var i = left & 15
        line = String(digits[byte=i:i+1], line)
        left >>= 4
    if _text(p, line) and _put(p, data, n) and _text(p, "\r\n"):
        return n
    return 0


def _observe(curl: Int, kind: c_int, data: Int, n: Int, ctx: Int) abi("C") -> c_int:
    # libcurl 7.88 may accept EOF after the final CR. Retain only four raw bytes.
    if kind == 3:  # CURLINFO_DATA_IN
        var p = _P(unsafe_from_address=ctx)
        var raw = _Bytes(unsafe_from_address=data)
        for i in range(max(0, n - 4), n):
            p[].tail = (p[].tail << 8) | UInt32(raw[unsafe_offset=i])
    return 0


def _complete(p: _P) -> Bool:
    var value = Int(0)
    var name: StaticString = "Transfer-Encoding"
    var count = external_call["mq_header", Int](p[].curl, name.unsafe_ptr(), Pointer(to=value))
    var chunked: StaticString = "chunked"
    return count == 0 or (count == 1 and p[].tail == 0x0d0a0d0a and external_call["strcasecmp", c_int](value, chunked.unsafe_ptr()) == 0)


def _progress(ctx: Int, a: Int, b: Int, c: Int, d: Int) abi("C") -> c_int:
    var p = _P(unsafe_from_address=ctx)
    if _now() >= p[].deadline or external_call["mq_socket_poll", c_int](p[].fd, c_int(0), c_int(0)) > 0:
        return 1
    return 0


def relay_sse(fd: Int, url: String, ca: String, budget_ms: Int) -> Int:
    """Relay a verified HTTPS GET to one borrowed downstream socket.

    Run on a blocking worker. Only HTTP 200 text/event-stream is admitted.
    No redirects or retries. Forward decoded bytes as chunks; finish only on
    successful transfer and a complete raw chunk boundary for chunked input.

    Args:
        fd: Connected Linux socket. Caller closes it on every return.
        url: Absolute HTTPS URL without NUL.
        ca: CA file path or '-' for system trust.
        budget_ms: Shared transfer and write budget, 1 through 2147483647 ms.

    Returns:
        Zero after the terminator, -1 for close-only after commitment, or
        502/504 for a permitted replacement response before commitment.
    """
    if fd < 0 or fd > 2147483647 or budget_ms <= 0 or budget_ms > 2147483647 or "\x00" in url or "\x00" in ca:
        return 502
    var curl = external_call["curl_easy_init", Int]()
    if not curl:
        return 502
    var state = _Stream(curl, c_int(fd), _now() + budget_ms, False, 0)
    var p = _P(unsafe_from_address=Int(Pointer(to=state)))
    var target = String(url, "\x00")
    var path = String(ca, "\x00")
    var rc = external_call["mq_https_perform", c_int](curl, target.as_bytes().unsafe_ptr(), Int(0) if ca == "-" else Int(path.as_bytes().unsafe_ptr()), budget_ms, p, _observe, _body, _progress)
    var result = 502
    if rc == 0 and _complete(p) and _begin(p) and _text(p, "0\r\n\r\n"):
        result = 0
    elif p[].committed:
        result = -1
    elif rc == 28 or _now() >= p[].deadline:
        result = 504
    external_call["curl_easy_cleanup", NoneType](curl)
    _ = state^
    return result
