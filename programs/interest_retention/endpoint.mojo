from std.ffi import c_int, external_call
from std.sys import argv
from consume import locked, snapshot
from packet_host import serve
from probe import crc, MAX_PAYLOAD
from server import append, sync


# Fixed durable filters: d/e subscribe to x, f subscribes to y.
def consumer_bit(name: UInt8) -> UInt8:
    if name == 100:
        return 1
    if name == 101:
        return 2
    if name == 102:
        return 4
    return 0


struct Store(Movable):
    var directory: c_int
    var seq: UInt8
    var pending: UInt8
    var delivered: UInt8
    var body: List[UInt8]

    def __init__(out self) raises:
        self.directory = locked(".", 0)
        self.seq = 0
        self.pending = 0
        self.delivered = 0
        self.body = List[UInt8]()
        var fd = locked("interest.snapshot", 0)
        var data = snapshot(fd, MAX_PAYLOAD + 8)
        _ = external_call["close", c_int](fd)
        if not len(data):
            self.save()
            return
        var end = len(data) - 4
        if end < 4 or data[0] != 0xD3:
            raise Error("invalid interest snapshot")
        var checksum = crc(data, 0, end)
        for j in range(4):
            if data[end + j] != UInt8(checksum >> UInt32(8 * j)):
                raise Error("snapshot checksum mismatch")
        self.seq = data[1]
        self.pending = data[2]
        self.delivered = data[3]
        if (
            self.pending > 4
            or (self.delivered & self.pending) != self.delivered
            or (not self.pending and end != 4)
            or (self.pending and not self.seq)
        ):
            raise Error("invalid interest state")
        self.body.extend(data[4:end])
        sync(self.directory)

    def save(self) raises:
        var data: List[UInt8] = [0xD3, self.seq, self.pending, self.delivered]
        data.extend(Span(self.body))
        var checksum = crc(data, 0, len(data))
        for j in range(4):
            data.append(UInt8(checksum >> UInt32(8 * j)))
        var stage = String("interest.stage\0")
        var dest = String("interest.snapshot\0")
        # O_WRONLY|O_CREAT|O_TRUNC|O_NOFOLLOW. Overwrite any abandoned stage.
        var fd = external_call["open", c_int](
            stage.as_bytes().unsafe_ptr(), c_int(0x20241), c_int(0o600)
        )
        if fd < 0:
            raise Error("stage open failed")
        try:
            append(fd, 0, data)
        finally:
            _ = external_call["close", c_int](fd)
        if (
            external_call["renameat", c_int](
                self.directory,
                stage.as_bytes().unsafe_ptr(),
                self.directory,
                dest.as_bytes().unsafe_ptr(),
            )
            != 0
        ):
            raise Error("snapshot replacement failed")
        sync(self.directory)

    def value(self) -> List[UInt8]:
        var reply: List[UInt8] = [86, self.seq]
        reply.extend(Span(self.body))
        return reply^

    def dispatch(mut self, req: List[UInt8], size: Int) raises -> List[UInt8]:
        if size < 2:
            return [82]
        if req[0] == 80 and not self.pending and self.seq < UInt8.max:
            if req[1] != 120 and req[1] != 121:
                return [82]
            self.seq += 1
            self.pending = 3 if req[1] == 120 else 4
            self.body.extend(req[2:size])
            self.save()
            return [65, self.seq]
        if req[0] == 81 and size == 2:
            if self.pending and req[1] == self.seq:
                return self.value()
            return [78]
        var bit = consumer_bit(req[1])
        if not bit:
            return [82]
        if req[0] == 84 and size == 2:
            if not (self.pending & bit):
                return [78]
            if not (self.delivered & bit):
                self.delivered |= bit
                self.save()
            return self.value()
        if (
            req[0] == 75
            and size == 3
            and req[2] == self.seq
            and (self.delivered & bit)
        ):
            self.pending &= ~bit
            self.delivered &= ~bit
            if not self.pending:
                self.body.clear()
            self.save()
            return [65, self.seq]
        return [82]


def main() raises:
    if len(argv()) != 3 or argv()[2] != "interest":
        raise Error("usage: endpoint ABSTRACT_SOCKET_NAME interest")
    var store = Store()
    serve[Store, Store.dispatch](store, String(argv()[1], "\0"))
