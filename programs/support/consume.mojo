from std.ffi import c_int, external_call
from std.sys import argv
from probe import scan, MAX_BYTES, SLOTS


def locked(path: String, mode: c_int) raises -> c_int:
    var name = String(path, "\0")
    var fd = external_call["openat", c_int](
        c_int(-100), name.as_bytes().unsafe_ptr(), mode
    )
    if fd < 0 or external_call["flock", c_int](fd, c_int(6)) != 0:
        raise Error("open or lock failed")
    return fd


def snapshot(fd: c_int, bound: Int) raises -> List[UInt8]:
    var data = List[UInt8](length=bound + 1, fill=0)
    var size = 0
    while size <= bound:
        var n = external_call["pread", Int](
            fd, data.unsafe_ptr().unsafe_offset(size), len(data) - size, size
        )
        if n == 0:
            data.resize(size, 0)
            return data^
        if n < 0:
            raise Error("read failed")
        size += n
    raise Error("file exceeds bound")


def line(text: String) raises:
    var data = text.as_bytes()
    if external_call["write", Int](
        c_int(1), data.unsafe_ptr(), len(data)
    ) != len(data):
        raise Error("output failed")


def main() raises:
    var args = argv()
    if len(args) != 3:
        raise Error("usage: consume JOURNAL CURSOR")
    # Process exit releases cursor ownership on every path, including SIGKILL.
    var cursor = locked(String(args[2]), 2)
    var journal = locked(String(args[1]), 0)
    var data = snapshot(journal, MAX_BYTES)
    var count = scan(data, len(data))
    if external_call["fsync", c_int](journal) != 0:
        raise Error("journal recovery sync failed")
    _ = external_call["close", c_int](journal)
    var history = snapshot(cursor, SLOTS)
    if len(history) > count:
        raise Error("cursor beyond journal")
    for i in range(len(history)):
        if history[i] != UInt8(i + 1):
            raise Error("invalid cursor history")
    if external_call["fsync", c_int](cursor) != 0:
        raise Error("cursor recovery sync failed")
    if len(history) == count:
        line("empty\n")
        return
    var pos = 0
    for _ in range(len(history)):
        pos += 7 + Int(data[pos + 2])
    var seq = len(history) + 1
    var length = Int(data[pos + 2])
    line(String("delivery ", seq, " ", length, "\n"))
    if (
        external_call["write", Int](
            c_int(1), data.unsafe_ptr().unsafe_offset(pos + 3), length
        )
        != length
    ):
        raise Error("delivery failed")
    var ack = String("ack ", seq, "\n")
    var ch = UInt8(0)
    for byte in ack.as_bytes():
        if (
            external_call["read", Int](c_int(0), Pointer(to=ch), Int(1)) != 1
            or ch != byte
        ):
            raise Error("expected ACK for outstanding sequence")
    ch = UInt8(seq)
    if (
        external_call["pwrite", Int](
            cursor, Pointer(to=ch), Int(1), len(history)
        )
        != 1
        or external_call["fsync", c_int](cursor) != 0
    ):
        raise Error("settlement unknown")
    line(String("settled ", seq, "\n"))
