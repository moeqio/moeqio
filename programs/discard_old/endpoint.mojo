from std.ffi import c_int, external_call
from std.sys import argv
from consume import locked, snapshot
from packet_host import serve
from probe import crc, MAX_PAYLOAD
from server import append, sync


# Linux, one private directory. Lock the directory, not the replaceable inode.
struct Store(Movable):
    var directory: c_int
    var policy: UInt8
    var seq: UInt8
    var body: List[UInt8]

    def __init__(out self, policy: UInt8) raises:
        self.directory = locked(".", 0)
        self.policy = policy
        self.seq = 0
        self.body = List[UInt8]()
        var fd = locked("retention.snapshot", 0)
        var data = snapshot(fd, MAX_PAYLOAD + 7)
        _ = external_call["close", c_int](fd)
        if not len(data):
            self.save(0, self.body)
            return
        if len(data) < 7 or data[0] != 0xD2 or data[1] != policy:
            raise Error("invalid snapshot or retention policy mismatch")
        var end = len(data) - 4
        var checksum = crc(data, 0, end)
        for j in range(4):
            if data[end + j] != UInt8(checksum >> UInt32(8 * j)):
                raise Error("snapshot checksum mismatch")
        self.seq = data[2]
        if (self.seq == 0 and end != 3) or (policy == 0 and self.seq > 1):
            raise Error("invalid retained sequence")
        self.body.extend(data[3:end])
        sync(self.directory)

    def save(self, seq: UInt8, body: List[UInt8]) raises:
        var data: List[UInt8] = [0xD2, self.policy, seq]
        data.extend(Span(body))
        var checksum = crc(data, 0, len(data))
        for j in range(4):
            data.append(UInt8(checksum >> UInt32(8 * j)))
        var stage = String("retention.stage\0")
        var dest = String("retention.snapshot\0")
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

    def dispatch(mut self, req: List[UInt8], size: Int) raises -> List[UInt8]:
        if req[0] == 81 and size == 2 and req[1] != 0:
            if req[1] != self.seq:
                return [78]
            var reply: List[UInt8] = [86, self.seq]
            reply.extend(Span(self.body))
            return reply^
        if (
            req[0] != 80
            or self.seq == UInt8.max
            or (self.policy == 0 and self.seq != 0)
        ):
            return [82]
        var body = List[UInt8]()
        body.extend(req[1:size])
        var seq = self.seq + 1
        self.save(seq, body)
        self.body = body^
        self.seq = seq
        return [65, seq]


def main() raises:
    if len(argv()) != 3 or (argv()[2] != "old" and argv()[2] != "new"):
        raise Error("usage: endpoint ABSTRACT_SOCKET_NAME old|new")
    var store = Store(UInt8(argv()[2] == "old"))
    serve[Store, Store.dispatch](store, String(argv()[1], "\0"))
