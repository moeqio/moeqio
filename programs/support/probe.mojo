from std.ffi import c_int, external_call
from std.sys import argv


comptime SLOTS = 8
comptime MAX_PAYLOAD = 32
comptime MAX_BYTES = SLOTS * (MAX_PAYLOAD + 7)


def crc(data: List[UInt8], start: Int, end: Int) -> UInt32:
    var value = UInt32.max
    for i in range(start, end):
        value ^= UInt32(data[i])
        for _ in range(8):
            var low = value & 1
            value >>= 1
            if low:
                value ^= 0xEDB88320
    return ~value


def scan(data: List[UInt8], size: Int) raises -> Int:
    var pos = 0
    var count = 0
    while pos < size:
        count += 1
        if count > SLOTS or size - pos < 7:
            raise Error("invalid journal")
        var length = Int(data[pos + 2])
        var end = pos + 3 + length
        if (
            data[pos] != 0xA1
            or Int(data[pos + 1]) != count
            or length > MAX_PAYLOAD
            or end + 4 > size
        ):
            raise Error("invalid journal")
        var checksum = crc(data, pos, end)
        for j in range(4):
            if data[end + j] != UInt8(checksum >> UInt32(8 * j)):
                raise Error("invalid journal checksum")
        pos = end + 4
    return count


def run(fd: c_int, append: Bool, payload: List[UInt8]) raises:
    # One cooperating process at a time, including recovery. LOCK_EX | LOCK_NB.
    if external_call["flock", c_int](fd, c_int(6)) != 0:
        raise Error("rejected: locked")
    var data = List[UInt8](length=MAX_BYTES + 1, fill=0)
    var size = 0
    while size < len(data):
        var n = external_call["pread", Int](
            fd, data.unsafe_ptr().unsafe_offset(size), len(data) - size, size
        )
        if n < 0:
            raise Error("journal read failed")
        if n == 0:
            break
        size += n
    var count = scan(data, size)
    if not append:
        # Adopt a complete but previously unconfirmed frame only after sync.
        if external_call["fsync", c_int](fd) != 0:
            raise Error("recovery sync failed")
        if (
            external_call["write", Int](c_int(1), data.unsafe_ptr(), size)
            != size
        ):
            raise Error("dump output failed")
        return
    if count == SLOTS or len(payload) > MAX_PAYLOAD:
        raise Error("rejected: capacity")
    var frame: List[UInt8] = [0xA1, UInt8(count + 1), UInt8(len(payload))]
    frame.extend(Span(payload))
    var checksum = crc(frame, 0, len(frame))
    for j in range(4):
        frame.append(UInt8(checksum >> UInt32(8 * j)))
    if external_call["pwrite", Int](
        fd, frame.unsafe_ptr(), len(frame), size
    ) != len(frame):
        raise Error("unknown: append write incomplete")
    if external_call["fsync", c_int](fd) != 0:
        raise Error("unknown: append sync failed")
    print("committed", count + 1)


def main() raises:
    var args = argv()
    var append = len(args) == 4 and args[1] == "append"
    if not append and not (len(args) == 3 and args[1] == "dump"):
        raise Error("usage: probe append JOURNAL PAYLOAD_FILE | dump JOURNAL")
    var payload = List[UInt8]()
    if append:
        with open(String(args[3]), "r") as src:
            payload = src.read_bytes(MAX_PAYLOAD + 1)
        if len(payload) > MAX_PAYLOAD:
            raise Error("rejected: payload too large")
    var path = String(args[2], "\x00")
    var fd = external_call["openat", c_int](
        c_int(-100), path.as_bytes().unsafe_ptr(), c_int(2)
    )
    if fd < 0:
        raise Error("journal open failed")
    # Process exit also releases the lock on exceptions or SIGKILL.
    run(fd, append, payload)
    _ = external_call["close", c_int](fd)
