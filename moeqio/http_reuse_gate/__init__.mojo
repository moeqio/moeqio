"""Sequential HTTP/1.1 only; no pipelining, pooling, or liveness guarantee."""
from moeqio.http_response_reader import ResponseReader, WireResponse
from moeqio.net.io_read import ReadOutcome, read_some_until


@fieldwise_init
struct ReuseResult(Movable):
    """Reuse result with response, reusable."""

    var response: WireResponse
    """Response for ReuseResult."""
    var reusable: Bool
    """Reusable for ReuseResult."""


def read_for_reuse_until(
    fd: Int,
    deadline: Int,
    request_allows_reuse: Bool = False,
    head_only: Bool = False,
) raises -> ReuseResult:
    """Borrow fd after a single ordinary HTTP request (not CONNECT/upgrade).

    The owner must discard it on error or a false verdict. Opt in only when
    the request itself permits persistence. RFC 9112 §§6.3,9.3; conservatively
    decline unknown Connection options. An eligible peer can still disconnect.

    Args:
        fd: Fd (Int).
        deadline: Deadline (Int).
        request_allows_reuse: Request allows reuse (Bool). Defaults to False.
        head_only: Head only (Bool). Defaults to False.

    Returns:
        The ReuseResult result of `read_for_reuse_until`.

    Raises:
        Reported failures include: read timed out; read cancelled; socket read failed.
    """
    var reader = ResponseReader(
        8192, 65536, head_only, allow_chunked=True, allow_close=True
    )
    var chunk = List[UInt8](length=4096, fill=0)
    while True:
        var r = read_some_until(fd, Span(chunk), deadline)
        if r.kind == ReadOutcome.DATA:
            if reader.feed(Span(chunk)[: r.count]):
                var response = reader^.finish()
                var eligible = request_allows_reuse
                if "connection" in response.headers:
                    eligible = (
                        eligible
                        and response.headers["connection"].lower()
                        == "keep-alive"
                    )
                return ReuseResult(response^, eligible)
        elif r.kind == ReadOutcome.EOF:
            reader.eof()
            return ReuseResult(reader^.finish(), False)
        elif r.kind == ReadOutcome.DEADLINE:
            raise Error("read timed out")
        elif r.kind == ReadOutcome.CANCELLED:
            raise Error("read cancelled")
        else:
            raise Error("socket read failed")
