from std.ffi import c_int, external_call
from std.sys import argv
from age_store import AgeStore, Record
from consume import locked, snapshot
from packet_host import serve
from probe import crc
from server import append, sync


struct Store(Movable):
    var directory: c_int
    var age: AgeStore
    var floor: Int64

    def __init__(out self, max_age: Int64, tick: Int64) raises:
        self.directory = locked(".", 0)
        self.age = AgeStore(max_age)
        self.floor = 0
        var fd = locked("age.snapshot", 0)
        var data = snapshot(fd, 5 + 8 * 2 + 4)
        _ = external_call["close", c_int](fd)
        if data:
            self.restore(data)
        self.age.advance(tick)
        self.save()

    def restore(mut self, data: List[UInt8]) raises:
        var end = len(data) - 4
        if (
            end < 5
            or (end - 5) % 2
            or data[0] != 0xA3
            or Int64(data[1]) != self.age.max_age
        ):
            raise Error("invalid age snapshot or policy mismatch")
        var checksum = crc(data, 0, end)
        for j in range(4):
            if data[end + j] != UInt8(checksum >> UInt32(8 * j)):
                raise Error("age snapshot checksum mismatch")
        self.age.now = Int64(data[2])
        self.age.last = Int64(data[3])
        self.floor = Int64(data[4])
        # Age eviction removes only prefixes: IDs are the suffix ending at last.
        var id = self.age.last - Int64((end - 5) // 2)
        if id < 0 or self.floor > self.age.last:
            raise Error("invalid sequence state")
        var previous: Int64 = 0
        for i in range(5, end, 2):
            var born = Int64(data[i])
            if born < previous or born > self.age.now:
                raise Error("invalid publication time")
            id += 1
            self.age.rows.append(Record(id, born, data[i + 1]))
            previous = born

    def save(self) raises:
        var data: List[UInt8] = [
            0xA3,
            UInt8(self.age.max_age),
            UInt8(self.age.now),
            UInt8(self.age.last),
            UInt8(self.floor),
        ]
        for row in self.age.rows:
            data.append(UInt8(row.tick))
            data.append(row.payload)
        var checksum = crc(data, 0, len(data))
        for j in range(4):
            data.append(UInt8(checksum >> UInt32(8 * j)))
        var stage = String("age.stage\0")
        var dest = String("age.snapshot\0")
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
        if size == 1 and req[0] == 71:  # G: explicit settlement progress
            return [70, UInt8(self.floor)]
        if size != 2:
            return [82]
        var arg = req[1]
        if req[0] == 81 and arg:  # Q: retained GET
            for row in self.age.rows:
                if row.id == Int64(arg):
                    return [86, arg, row.payload]
            return [78]
        if req[0] == 84 and Int64(arg) >= self.age.now:
            self.age.advance(Int64(arg))
            self.save()
            return [75]
        if req[0] == 80 and self.age.last < 255:
            var id = self.age.publish(self.age.now, arg)
            if id:
                self.save()
                return [65, UInt8(id)]
        if req[0] == 83 and arg and self.age.ack(self.floor, Int64(arg)):
            self.save()
            return [65, arg]
        return [82]


def main() raises:
    if len(argv()) != 4:
        raise Error("usage: endpoint ABSTRACT_SOCKET_NAME MAX_AGE START_TICK")
    var age = Int(argv()[2])
    var tick = Int(argv()[3])
    if age < 1 or age > 255 or tick < 0 or tick > 255:
        raise Error("age or tick outside clock range")
    var store = Store(Int64(age), Int64(tick))
    serve[Store, Store.dispatch](store, String(argv()[1], "\0"))
