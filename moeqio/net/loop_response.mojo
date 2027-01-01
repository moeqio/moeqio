"""Loop response: read_response_until."""

from moeqio.http_response_reader import ResponseReader, WireResponse
from .io_read import ReadOutcome, read_some_until


def read_response_until(
    fd: Int,
    deadline: Int,
    head_only: Bool,
    allow_chunked: Bool = False,
    allow_close: Bool = False,
    finish_204: Bool = False,
) raises -> WireResponse:
    """Read through EOF, or a validated 204 when requested, under one deadline.

    Args:
        fd: Fd (Int).
        deadline: Deadline (Int).
        head_only: Head only (Bool).
        allow_chunked: Allow chunked (Bool). Defaults to False.
        allow_close: Allow close (Bool). Defaults to False.
        finish_204: Finish 204 (Bool). Defaults to False.

    Returns:
        The WireResponse result of `read_response_until`.

    Raises:
        Reported failures include: read timed out; read cancelled; socket read failed.
    """
    var reader = ResponseReader(
        8192, 65536, head_only, allow_chunked, allow_close
    )
    var chunk = List[UInt8](length=4096, fill=0)
    while True:
        var r = read_some_until(fd, Span(chunk), deadline)
        if r.kind == ReadOutcome.DATA:
            # Validate the entire read, including any already-received suffix.
            var complete = reader.feed(Span(chunk)[: r.count])
            if complete and finish_204 and reader.is_no_content():
                return reader^.finish()
        elif r.kind == ReadOutcome.EOF:
            reader.eof()
            return reader^.finish()
        elif r.kind == ReadOutcome.DEADLINE:
            raise Error("read timed out")
        elif r.kind == ReadOutcome.CANCELLED:
            raise Error("read cancelled")
        else:
            raise Error("socket read failed")
