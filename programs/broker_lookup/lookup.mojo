from std.ffi import c_int, external_call
from std.sys import argv
from std.sys._libc_errno import ErrNo, get_errno
from consume import line, locked, snapshot
from probe import MAX_BYTES, scan


def retained(data: List[UInt8], seq: UInt8) -> List[UInt8]:
    # Only called with a complete, scan-validated image under the journal lock.
    var pos = 0
    while pos < len(data):
        var end = pos + 3 + Int(data[pos + 2])
        if data[pos + 1] == seq:
            var reply: List[UInt8] = [86, seq]  # V, even for zero payload
            reply.extend(data[pos + 3 : end])
            return reply^
        pos = end + 4  # skip CRC
    return [78]  # N


def answer(fd: c_int, data: List[UInt8]):
    var req = List[UInt8](length=2, fill=0)
    var n = external_call["recv", Int](fd, req.unsafe_ptr(), 2, c_int(0x20))
    if n <= 0:
        return
    var reply: List[UInt8] = [82]
    if n == 2 and req[0] == 81 and req[1] != 0:
        reply = retained(data, req[1])
    _ = external_call["send", Int](
        fd, reply.unsafe_ptr(), len(reply), c_int(0x4000)
    )


def main() raises:
    if len(argv()) != 2:
        raise Error("usage: lookup ABSTRACT_SOCKET_NAME (cwd: broker state)")
    # Read-only open, same exclusive flock as the writer, held to process exit.
    var journal = locked("journal", 0)
    var data = snapshot(journal, MAX_BYTES)
    _ = scan(data, len(data))
    var name = String(argv()[1], "\0")
    var listener = external_call["broker_socket", c_int](
        name.as_bytes().unsafe_ptr(), c_int(1)
    )
    if listener < 0:
        raise Error("listen failed")
    line("ready\n")
    while True:
        var fd = external_call["accept", c_int](listener, Int(0), Int(0))
        if fd < 0:
            if get_errno() == ErrNo.EAGAIN or get_errno() == ErrNo.EINTR:
                continue
            raise Error("accept failed")
        answer(fd, data)
        _ = external_call["close", c_int](fd)
