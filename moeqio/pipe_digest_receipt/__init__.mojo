"""One-shot digest receipt for the Linux framed pipe wire format."""
from std.ffi import c_int, external_call
from std.sys._libc_errno import ErrNo, get_errno
from moeqio.http_chunk_writer import ChunkWriter
from moeqio.net.chunk_stream import _now_ms, _wait


def _upload(src: c_int, sock: c_int, end: Int, ctx: Int) raises:
    # Stage just one writer emission. Even the largest frame fits a minimum
    # capacity Linux pipe (4096 bytes), so the writer never waits for itself.
    var ends = List[c_int](length=2, fill=-1)
    if external_call["pipe", c_int](ends.unsafe_ptr()) != 0:
        raise Error("cannot open staging pipe")
    try:
        var writer = ChunkWriter(
            open(String("/proc/self/fd/", Int(ends[1])), "w"), Int.max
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
                if (
                    external_call["EVP_DigestUpdate", c_int](
                        ctx, wire.unsafe_ptr().unsafe_offset(offset), sent
                    )
                    != 1
                ):
                    raise Error("digest update failed")
                offset += sent
            if not n:
                return
    finally:
        _ = external_call["close", c_int](ends[1])
        _ = external_call["close", c_int](ends[0])


def _check_receipt(sock: c_int, expected: List[UInt8], end: Int) raises:
    # Fixed-size reply followed by EOF. One extra byte suffices to reject.
    var reply = List[UInt8](length=33, fill=0)
    var count = 0
    while count < len(reply):
        _wait(sock, 1, end)
        var n = external_call["recv", Int](
            sock,
            reply.unsafe_ptr().unsafe_offset(count),
            len(reply) - count,
            c_int(0x40),
        )
        if n < 0:
            if get_errno() == ErrNo.EINTR or get_errno() == ErrNo.EAGAIN:
                continue
            raise Error("receipt read failed")
        if n == 0:
            break
        count += n
    if count != len(expected):
        raise Error("invalid receipt length")
    for i in range(count):
        if reply[i] != expected[i]:
            raise Error("receipt digest mismatch")


def upload_verified(src: c_int, sock: c_int, budget_ms: Int) raises:
    """Borrow exclusive descriptors. On any error discard the connection, never replay.

    Args:
        src: Src (c_int).
        sock: Sock (c_int).
        budget_ms: Budget ms (Int).

    Raises:
        Reported failures include: invalid upload budget; digest allocation failed; digest initialization failed; digest finalization failed.
    """
    if budget_ms < 1 or budget_ms > 2147483647:
        raise Error("invalid upload budget")
    var end = _now_ms() + budget_ms
    var ctx = external_call["EVP_MD_CTX_new", Int]()
    if not ctx:
        raise Error("digest allocation failed")
    try:
        var sha256 = external_call["EVP_sha256", Int]()
        if external_call["EVP_DigestInit_ex", c_int](ctx, sha256, Int(0)) != 1:
            raise Error("digest initialization failed")
        _upload(src, sock, end, ctx)
        var digest = List[UInt8](length=32, fill=0)
        var length = UInt32(0)
        if (
            external_call["EVP_DigestFinal_ex", c_int](
                ctx, digest.unsafe_ptr(), Pointer(to=length)
            )
            != 1
            or length != 32
        ):
            raise Error("digest finalization failed")
        _check_receipt(sock, digest, end)
    finally:
        external_call["EVP_MD_CTX_free", NoneType](ctx)
