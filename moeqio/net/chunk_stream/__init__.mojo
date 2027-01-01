"""Linux LP64, synchronous pipe-to-socket chunk body adapter."""
from std.ffi import c_int, external_call
from std.sys._libc_errno import ErrNo, get_errno
from moeqio.http_chunk_writer import ChunkWriter


@fieldwise_init
struct _PollFD(Movable):
    var fd: c_int
    var events: Int16
    var revents: Int16


@fieldwise_init
struct _Timespec(Movable):
    var sec: Int
    var ns: Int


def _now_ms() raises -> Int:
    var ts = _Timespec(0, 0)
    if external_call["clock_gettime", c_int](c_int(1), Pointer(to=ts)) != 0:
        raise Error("clock_gettime failed")
    return ts.sec * 1000 + ts.ns // 1_000_000


def _wait(fd: c_int, events: Int16, end: Int) raises:
    var p = _PollFD(fd, events, 0)
    while True:
        var left = end - _now_ms()
        if left <= 0:
            raise Error("upload timeout")
        var n = external_call["poll", c_int](
            Pointer(to=p), UInt(1), c_int(left)
        )
        if n > 0 and _now_ms() < end:
            return
        if n < 0 and get_errno() != ErrNo.EINTR:
            raise Error("upload poll failed")


def forward_chunks(src: c_int, sock: c_int, limit: Int, budget_ms: Int) raises:
    """Borrow a sole-reader input pipe and connected socket. Never retry on error.

    Args:
        src: Src (c_int).
        sock: Sock (c_int).
        limit: Upper bound for the operation.
        budget_ms: Budget ms (Int).

    Raises:
        Reported failures include: invalid upload budget; cannot open staging pipe; upload read failed; staging read failed; upload send failed.
    """
    if budget_ms < 1 or budget_ms > 2147483647:
        raise Error("invalid upload budget")
    var end = _now_ms() + budget_ms
    # Stage just one writer emission. Even the largest frame fits a minimum
    # capacity Linux pipe (4096 bytes), so the writer never waits for itself.
    var ends = List[c_int](length=2, fill=-1)
    if external_call["pipe", c_int](ends.unsafe_ptr()) != 0:
        raise Error("cannot open staging pipe")
    try:
        var writer = ChunkWriter(
            open(String("/proc/self/fd/", Int(ends[1])), "w"), limit
        )
        var data = List[UInt8](length=2048, fill=0)
        var wire = List[UInt8](length=4096, fill=0)
        while True:
            _wait(src, 1, end)
            var n = external_call["read", Int](
                src, data.unsafe_ptr(), len(data)
            )
            if n < 0:
                if get_errno() == ErrNo.EINTR or get_errno() == ErrNo.EAGAIN:
                    continue
                raise Error("upload read failed")
            if n:
                writer.write(Span(data)[:n])
            else:
                writer.finish()
            # All writes completed before this read, with no other pipe reader.
            var count = external_call["read", Int](
                ends[0], wire.unsafe_ptr(), len(wire)
            )
            if count <= 0:
                raise Error("staging read failed")
            var offset = 0
            while offset < count:
                _wait(sock, 4, end)
                # MSG_DONTWAIT | MSG_NOSIGNAL; leave caller's fd flags intact.
                var sent = external_call["send", Int](
                    sock,
                    wire.unsafe_ptr().unsafe_offset(offset),
                    count - offset,
                    c_int(0x4040),
                )
                if sent <= 0:
                    if sent < 0 and (
                        get_errno() == ErrNo.EINTR
                        or get_errno() == ErrNo.EAGAIN
                    ):
                        continue
                    raise Error("upload send failed")
                offset += sent
            if not n:
                return
    finally:
        _ = external_call["close", c_int](ends[1])
        _ = external_call["close", c_int](ends[0])
