"""Bounded informational response sequencing for a single GET exchange."""
from moeqio.http_response_reader import ResponseReader, WireResponse
from moeqio.net.io_read import ReadOutcome, read_some_until


comptime MAX_INTERIM_HEADS = 4
"""Max interim heads for interim response."""
comptime MAX_INTERIM_BYTES = 4096
"""Max interim bytes for interim response."""


def _check_interim(head: List[UInt8]) raises:
    var lines = String(from_utf8=head).split("\r\n")
    var status = lines[0].as_bytes()
    if (
        not lines[0].startswith("HTTP/1.1 1")
        or len(status) < 13
        or not (48 <= Int(status[10]) <= 57 and 48 <= Int(status[11]) <= 57)
        or status[12] != 32
    ):
        raise Error("invalid informational status")
    if status[10] == 48 and status[11] == 49:
        raise Error("protocol upgrade unsupported")
    for i in range(1, len(lines) - 2):
        var colon = lines[i].find(":").or_else(-1)
        if colon <= 0:
            raise Error("invalid informational field")
        var name = String(lines[i][byte=:colon]).lower()
        for b in name.as_bytes():
            if not (97 <= Int(b) <= 122 or 48 <= Int(b) <= 57 or b == 45):
                raise Error("unsupported informational field name")
        if (
            name == "content-length"
            or name == "transfer-encoding"
            or name == "upgrade"
        ):
            raise Error("unexpected informational framing")


def read_get_response_until(fd: Int, deadline: Int) raises -> WireResponse:
    """Borrow a nonblocking fd in a task child. Return only after clean EOF.

    Args:
        fd: Fd (Int).
        deadline: Deadline (Int).

    Returns:
        The WireResponse result of `read_get_response_until`.

    Raises:
        Reported failures include: response read failed or expired; informational byte limit exceeded; invalid response head byte; informational count limit exceeded.
    """
    var final = ResponseReader(8192, 65536)
    var in_final = False
    var head = List[UInt8]()
    var count = 0
    var used = 0
    var buf = List[UInt8](length=4096, fill=0)
    while True:
        var read = read_some_until(fd, Span(buf), deadline)
        if read.kind == ReadOutcome.EOF:
            final.eof()
            return final^.finish()
        if read.kind != ReadOutcome.DATA:
            raise Error("response read failed or expired")
        var data = Span(buf)[: read.count]
        if in_final:
            _ = final.feed(data)
            continue
        for i in range(len(data)):
            var b = data[i]
            var n = len(head)
            if n >= 10 and n >= MAX_INTERIM_BYTES - used:
                raise Error("informational byte limit exceeded")
            var after_cr = n > 0 and head[n - 1] == 13
            if (
                after_cr != (b == 10)
                or (b < 32 and b != 9 and b != 10 and b != 13)
                or b > 126
            ):
                raise Error("invalid response head byte")
            head.append(b)
            if n == 9:
                # Peek only through the first status digit. Replay every final
                # byte, including the unexamined tail, to the normal reader.
                if b != 49:
                    in_final = True
                    _ = final.feed(Span(head))
                    _ = final.feed(data[i + 1 :])
                    break
                if count == MAX_INTERIM_HEADS:
                    raise Error("informational count limit exceeded")
                if len(head) > MAX_INTERIM_BYTES - used:
                    raise Error("informational byte limit exceeded")
            if n >= 3 and b == 10 and head[n - 2] == 10:
                _check_interim(head)
                count += 1
                used += len(head)
                head.clear()