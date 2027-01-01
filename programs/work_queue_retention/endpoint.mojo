from std.ffi import c_int, external_call
from std.sys import argv
from consume import locked, snapshot
from packet_host import serve
from probe import crc, MAX_PAYLOAD
from server import append, sync


comptime AVAILABLE = UInt8(0)
comptime DELIVERED = UInt8(1)
comptime SETTLED = UInt8(2)


@fieldwise_init
struct Record(Movable):
    var state: UInt8
    var body: List[UInt8]


struct Store(Movable):
    var directory: c_int
    var workqueue: Bool
    # Index + 1 is the permanent sequence, even when body bytes are gone.
    var records: List[Record]

    def __init__(out self, workqueue: Bool) raises:
        self.directory = locked(".", 0)
        self.workqueue = workqueue
        self.records = List[Record]()
        var fd = locked("queue.snapshot", 0)
        var data = snapshot(fd, 7 + 255 * (MAX_PAYLOAD + 2))
        _ = external_call["close", c_int](fd)
        if not data:
            self.save()
            return
        if len(data) < 7 or data[0] != 0xD9 or data[1] != UInt8(workqueue):
            raise Error("invalid queue snapshot or policy mismatch")
        var end = len(data) - 4
        var checksum = crc(data, 0, end)
        for j in range(4):
            if data[end + j] != UInt8(checksum >> UInt32(8 * j)):
                raise Error("queue checksum mismatch")
        var pos = 3
        for _ in range(Int(data[2])):
            if pos + 2 > end:
                raise Error("missing queue record")
            var state = data[pos]
            var n = Int(data[pos + 1])
            pos += 2
            if (
                state > SETTLED
                or n > MAX_PAYLOAD
                or pos + n > end
                or (workqueue and state == SETTLED and n != 0)
            ):
                raise Error("invalid queue record")
            var body = List[UInt8]()
            body.extend(data[pos : pos + n])
            self.records.append(Record(state, body^))
            pos += n
        if pos != end:
            raise Error("unexpected queue bytes")
        sync(self.directory)

    def save(self) raises:
        var data: List[UInt8] = [
            0xD9,
            UInt8(self.workqueue),
            UInt8(len(self.records)),
        ]
        for i in range(len(self.records)):
            ref rec = self.records[i]
            data.append(rec.state)
            data.append(UInt8(len(rec.body)))
            data.extend(Span(rec.body))
        var checksum = crc(data, 0, len(data))
        for j in range(4):
            data.append(UInt8(checksum >> UInt32(8 * j)))
        var stage = String("queue.stage\0")
        var dest = String("queue.snapshot\0")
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
        if req[0] == 80:  # Publish
            if len(self.records) == 255:
                return [82]
            var body = List[UInt8]()
            body.extend(req[1:size])
            self.records.append(Record(AVAILABLE, body^))
            self.save()
            return [65, UInt8(len(self.records))]
        if size != 2 or req[1] == 0:
            return [82]
        var i = Int(req[1]) - 1
        if req[0] == 75:  # ACK only a delivered, unsettled record.
            if i >= len(self.records) or self.records[i].state != DELIVERED:
                return [82]
            self.records[i].state = SETTLED
            if self.workqueue:
                self.records[i].body = List[UInt8]()
            self.save()
            return [83, req[1]]
        if req[0] != 68 and req[0] != 81:
            return [82]
        var deliver = req[0] == 68
        if i >= len(self.records) or (
            self.records[i].state == SETTLED and (deliver or self.workqueue)
        ):
            return [78]
        if deliver and self.records[i].state == AVAILABLE:
            self.records[i].state = DELIVERED
            self.save()
        var reply: List[UInt8] = [86, req[1]]
        reply.extend(Span(self.records[i].body))
        return reply^


def main() raises:
    if len(argv()) != 3 or (argv()[2] != "limits" and argv()[2] != "workqueue"):
        raise Error("usage: endpoint ABSTRACT_SOCKET_NAME limits|workqueue")
    var store = Store(argv()[2] == "workqueue")
    serve[Store, Store.dispatch](store, String(argv()[1], "\0"))
