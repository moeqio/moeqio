from std.ffi import c_int, external_call
from std.sys import argv
from std.sys._libc_errno import ErrNo, get_errno
from consume import line, locked, snapshot
from probe import crc, scan, MAX_BYTES, MAX_PAYLOAD, SLOTS


def sync(fd: c_int) raises:
    if external_call["fsync", c_int](fd) != 0:
        raise Error("sync failed")


def append(fd: c_int, offset: Int, data: List[UInt8]) raises:
    if external_call["pwrite", Int](
        fd, data.unsafe_ptr(), len(data), offset
    ) != len(data):
        raise Error("incomplete append")
    sync(fd)


struct Durable(Movable):
    var fd: c_int
    var history: List[UInt8]
    var pending: UInt8

    def __init__(out self, path: String, count: Int) raises:
        self.pending = 0
        self.fd = locked(path, 2)
        self.history = snapshot(self.fd, SLOTS)
        for i in range(len(self.history)):
            var seq = self.history[i]
            if seq == 0 or Int(seq) > count or seq in self.history[:i]:
                raise Error("invalid settlement history")
        sync(self.fd)

    def selected(
        mut self, op: UInt8, seq: UInt8, data: List[UInt8], count: Int
    ) raises -> List[UInt8]:
        if seq == 0:
            return [82]
        if op == 75:  # K
            if self.pending != seq:
                return [82]
            return self.settle(seq, count, 83)
        if self.pending or Int(seq) > count or seq in self.history:
            return [78]
        var pos = 0
        for _ in range(1, Int(seq)):
            pos += 7 + Int(data[pos + 2])
        self.pending = seq
        var reply: List[UInt8] = [86, seq]
        reply.extend(data[pos + 3 : pos + 3 + Int(data[pos + 2])])
        return reply^

    def settle(
        mut self, seq: UInt8, count: Int, confirmation: UInt8
    ) raises -> List[UInt8]:
        if seq == 0 or Int(seq) > count or seq in self.history:
            return [82]
        var one: List[UInt8] = [seq]
        append(self.fd, len(self.history), one)
        self.history.append(seq)
        if self.pending == seq:
            self.pending = 0
        return [confirmation, seq]

    def request(
        mut self, req: List[UInt8], size: Int, data: List[UInt8], count: Int
    ) raises -> List[UInt8]:
        if size == 3 and req[0] == 73:  # I durable after-sequence
            if not self.pending:
                for seq in range(Int(req[2]) + 1, count + 1):
                    if UInt8(seq) not in self.history:
                        return self.selected(68, UInt8(seq), data, count)
            return [78]
        if size == 3 and req[0] == 83:
            return self.settle(req[2], count, 65)
        elif size == 2 and req[0] == 71:  # progress
            var floor = 0
            while UInt8(floor + 1) in self.history:
                floor += 1
            return [70, UInt8(floor)]
        elif size == 2 and req[0] == 76:  # pull outstanding snapshot
            var reply: List[UInt8] = [68]
            var pos = 0
            for seq in range(1, count + 1):
                var end = pos + 3 + Int(data[pos + 2])
                if UInt8(seq) not in self.history:
                    reply.extend(data[pos + 1 : end])
                pos = end + 4
            return reply^
        return [82]


struct Broker(Movable):
    var fd: c_int
    var data: List[UInt8]
    var count: Int
    var alpha: Durable
    var beta: Durable

    def __init__(out self) raises:
        self.fd = locked("journal", 2)
        self.data = snapshot(self.fd, MAX_BYTES)
        self.count = scan(self.data, len(self.data))
        sync(self.fd)
        self.alpha = Durable("alpha", self.count)
        self.beta = Durable("beta", self.count)

    def dispatch(mut self, req: List[UInt8], size: Int) raises -> List[UInt8]:
        if req[0] == 80 and size <= MAX_PAYLOAD + 1 and self.count < SLOTS:
            var seq = UInt8(self.count + 1)
            var frame: List[UInt8] = [0xA1, seq, UInt8(size - 1)]
            frame.extend(req[1:size])
            var sum = crc(frame, 0, len(frame))
            for i in range(4):
                frame.append(UInt8(sum >> UInt32(i * 8)))
            append(self.fd, len(self.data), frame)
            self.data.extend(Span(frame))
            self.count += 1
            return [65, seq]
        if size == 2 and req[0] == 81 and req[1] != 0:  # retained sequence
            var pos = 0
            while pos < len(self.data):
                var end = pos + 3 + Int(self.data[pos + 2])
                if self.data[pos + 1] == req[1]:
                    var value: List[UInt8] = [86, req[1]]
                    value.extend(self.data[pos + 3 : end])
                    return value^
                pos = end + 4  # skip CRC
            return [78]  # missing (not an empty value)
        if req[0] == 68 or req[0] == 75:  # selected delivery / ACK
            if size == 2:  # WorkQueue adapter implicitly selects alpha
                return self.alpha.selected(
                    req[0], req[1], self.data, self.count
                )
            if size == 3 and req[1] == 97:
                return self.alpha.selected(
                    req[0], req[2], self.data, self.count
                )
            if size == 3 and req[1] == 98:
                return self.beta.selected(req[0], req[2], self.data, self.count)
            return [82]
        if size >= 2:
            if req[1] == 97:
                return self.alpha.request(req, size, self.data, self.count)
            if req[1] == 98:
                return self.beta.request(req, size, self.data, self.count)
        return [82]


def main() raises:
    if len(argv()) != 2:
        raise Error(
            "usage: server ABSTRACT_SOCKET_NAME (cwd: private state directory)"
        )
    var broker = Broker()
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
            if get_errno() == ErrNo.EINTR or get_errno() == ErrNo.EAGAIN:
                continue
            raise Error("accept failed")
        try:
            var req = List[UInt8](length=MAX_PAYLOAD + 1, fill=0)
            # MSG_TRUNC returns original packet length, never publish a prefix.
            var n = external_call["recv", Int](
                fd, req.unsafe_ptr(), len(req), c_int(0x20)
            )
            if n > 0:
                var reply: List[UInt8] = [82]
                if n <= len(req):
                    reply = broker.dispatch(req, n)
                # A lost reply is unknown to the caller; never replay a mutation.
                _ = external_call["send", Int](
                    fd, reply.unsafe_ptr(), len(reply), c_int(0x4000)
                )
        finally:
            _ = external_call["close", c_int](fd)
