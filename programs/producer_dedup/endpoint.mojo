from std.ffi import c_int, external_call
from std.sys import argv
from consume import locked, snapshot
from packet_host import serve
from probe import MAX_PAYLOAD, SLOTS, crc
from server import append, sync


# Frame: version, key length, body length, exclusive expiry (u64 LE),
# key, body, CRC32 LE. Sequence is the immutable 1-based frame ordinal.
comptime HEADER = 11
comptime FRAME_MAX = HEADER + MAX_PAYLOAD + 4


def expiry(data: List[UInt8], pos: Int) -> UInt64:
    var value: UInt64 = 0
    for j in range(8):
        value |= UInt64(data[pos + 3 + j]) << UInt64(8 * j)
    return value


struct Store(Movable):
    var fd: c_int
    var data: List[UInt8]
    var offsets: List[Int]
    var window: Int

    def __init__(out self, window: Int) raises:
        self.fd = locked("producer.journal", 2)
        self.data = snapshot(self.fd, SLOTS * FRAME_MAX)
        self.offsets = List[Int]()
        self.window = window
        var pos = 0
        while pos < len(self.data):
            if len(self.offsets) == SLOTS or len(self.data) - pos < HEADER + 4:
                raise Error("incomplete or oversized producer journal")
            var k = Int(self.data[pos + 1])
            var n = Int(self.data[pos + 2])
            var end = pos + HEADER + k + n
            if (
                self.data[pos] != 0xD1
                or k + n + Int(k != 0) > MAX_PAYLOAD
                or end + 4 > len(self.data)
                or (expiry(self.data, pos) == 0) != (k == 0)
            ):
                raise Error("invalid producer frame")
            var checksum = crc(self.data, pos, end)
            for j in range(4):
                if self.data[end + j] != UInt8(checksum >> UInt32(8 * j)):
                    raise Error("invalid producer checksum")
            self.offsets.append(pos)
            pos = end + 4
        sync(self.fd)

    def dispatch(mut self, req: List[UInt8], size: Int) raises -> List[UInt8]:
        if req[0] == 81 and size == 2 and req[1] != 0:  # Q
            var seq = Int(req[1])
            if seq > len(self.offsets):
                return [78]
            var pos = self.offsets[seq - 1]
            var start = pos + HEADER + Int(self.data[pos + 1])
            var reply: List[UInt8] = [86, req[1]]
            reply.extend(self.data[start : start + Int(self.data[pos + 2])])
            return reply^

        var k = 0
        var start = 1
        var until: UInt64 = 0
        if req[0] == 73:  # I key_length key body
            if size < 3 or req[1] == 0 or Int(req[1]) > size - 2:
                return [82]
            k = Int(req[1])
            start = 2
            var now = external_call["time", Int](Int(0))
            if now < 0:
                raise Error("wall clock unavailable")
            until = UInt64(now) + UInt64(self.window)
            # Newest matching generation governs; duplicates never renew it.
            for i in range(len(self.offsets) - 1, -1, -1):
                var pos = self.offsets[i]
                if (
                    Int(self.data[pos + 1]) == k
                    and self.data[pos + HEADER : pos + HEADER + k]
                    == req[start : start + k]
                ):
                    if UInt64(now) < expiry(self.data, pos):
                        return [68, UInt8(i + 1)]
                    break
        elif req[0] != 80:  # plain P has no ID
            return [82]
        if len(self.offsets) == SLOTS:
            return [82]
        var frame: List[UInt8] = [0xD1, UInt8(k), UInt8(size - start - k)]
        for j in range(8):
            frame.append(UInt8(until >> UInt64(8 * j)))
        frame.extend(req[start:size])
        var checksum = crc(frame, 0, len(frame))
        for j in range(4):
            frame.append(UInt8(checksum >> UInt32(8 * j)))
        append(self.fd, len(self.data), frame)
        self.offsets.append(len(self.data))
        self.data.extend(Span(frame))
        return [65, UInt8(len(self.offsets))]


def main() raises:
    if len(argv()) != 3:
        raise Error("usage: endpoint ABSTRACT_SOCKET_NAME WINDOW_SECONDS")
    var window = Int(argv()[2])
    if window < 1 or window > 2147483647:
        raise Error("invalid dedup window")
    var store = Store(window)
    serve[Store, Store.dispatch](store, String(argv()[1], "\0"))
