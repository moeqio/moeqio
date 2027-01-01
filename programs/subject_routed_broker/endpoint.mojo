"""Opt-in two-route packet broker. Subjects and opaque bodies share one CRC frame."""
from std.ffi import c_int
from std.sys import argv
from consume import locked, snapshot
from packet_host import serve
from probe import MAX_BYTES, MAX_PAYLOAD, SLOTS, crc, scan
from server import append, sync
from moeqio.nats_subject_filter import SubjectFilter
from moeqio.messaging.nats_wire import _valid_subject


def subject(record: List[UInt8]) raises -> String:
    if not record or Int(record[0]) >= len(record):
        raise Error("invalid subject length")
    var raw = record[1 : 1 + Int(record[0])]
    for c in raw:
        if c > 127:
            raise Error("non-ASCII subject")
    var name = String(unsafe_from_utf8=raw)
    if not _valid_subject(name):
        raise Error("invalid subject")
    return name^


struct Stream(Movable):
    var fd: c_int
    var size: Int
    var records: List[List[UInt8]]

    def __init__(out self, path: String) raises:
        self.fd = locked(path, 2)
        var data = snapshot(self.fd, MAX_BYTES)
        self.size = len(data)
        var count = scan(data, self.size)
        self.records = List[List[UInt8]]()
        var pos = 0
        for _ in range(count):
            var end = pos + 3 + Int(data[pos + 2])
            var record = List(data[pos + 3 : end])
            _ = subject(record)
            self.records.append(record^)
            pos = end + 4
        sync(self.fd)

    def publish(
        mut self, var record: List[UInt8], stream: UInt8
    ) raises -> List[UInt8]:
        if len(self.records) == SLOTS or len(record) > MAX_PAYLOAD:
            return [82]
        var seq = UInt8(len(self.records) + 1)
        var frame: List[UInt8] = [0xA1, seq, UInt8(len(record))]
        frame.extend(Span(record))
        var checksum = crc(frame, 0, len(frame))
        for i in range(4):
            frame.append(UInt8(checksum >> UInt32(i * 8)))
        append(self.fd, self.size, frame)
        self.size += len(frame)
        self.records.append(record^)
        return [65, stream, seq]

    def lookup(self, seq: UInt8) -> List[UInt8]:
        if seq == 0 or Int(seq) > len(self.records):
            return [78]
        var reply: List[UInt8] = [86, seq]
        reply.extend(Span(self.records[Int(seq) - 1]))
        return reply^


struct Cursor(Movable):
    var fd: c_int
    var delivered: Int
    var last: Int

    def __init__(
        out self, path: String, store: Stream, pattern: SubjectFilter
    ) raises:
        self.fd = locked(path, 2)
        var history = snapshot(self.fd, SLOTS)
        self.delivered = len(history)
        self.last = 0
        for seq in history:
            if Int(seq) <= self.last or Int(seq) > len(store.records):
                raise Error("invalid filtered cursor")
            for i in range(self.last, Int(seq)):
                if pattern.matches(subject(store.records[i])) != (
                    i + 1 == Int(seq)
                ):
                    raise Error(
                        "filtered cursor skipped or included wrong subject"
                    )
            self.last = Int(seq)
        sync(self.fd)

    def pull(
        mut self, store: Stream, pattern: SubjectFilter
    ) raises -> List[UInt8]:
        for i in range(self.last, len(store.records)):
            if pattern.matches(subject(store.records[i])):
                var seq = UInt8(i + 1)
                var entry: List[UInt8] = [seq]
                append(self.fd, self.delivered, entry)
                self.delivered += 1
                self.last = i + 1
                var reply: List[UInt8] = [68, seq]
                reply.extend(Span(store.records[i]))
                return reply^
        return [78]


struct Broker(Movable):
    var joined: Bool
    var streams: List[Stream]
    var filters: List[SubjectFilter]
    var cursors: List[Cursor]

    def __init__(out self, joined: Bool, a: String, b: String) raises:
        self.joined = joined
        self.filters = [SubjectFilter(a), SubjectFilter(b)]
        self.streams = List[Stream]()
        self.cursors = List[Cursor]()
        if joined:
            self.streams.append(Stream("stream-all"))
            self.cursors.append(
                Cursor("cursor-a", self.streams[0], self.filters[0])
            )
            self.cursors.append(
                Cursor("cursor-b", self.streams[0], self.filters[1])
            )
        else:
            self.streams.append(Stream("stream-a"))
            self.streams.append(Stream("stream-b"))

    def dispatch(mut self, req: List[UInt8], size: Int) raises -> List[UInt8]:
        if req[0] == 80:
            var record = List(req[1:size])
            var name: String
            try:
                name = subject(record)
            except:
                return [82]
            var a = self.filters[0].matches(name)
            var b = self.filters[1].matches(name)
            if not (a or b) or (not self.joined and a and b):
                return [82]
            if self.joined:
                return self.streams[0].publish(record^, 115)
            var i = Int(b)
            return self.streams[i].publish(record^, UInt8(97 + i))
        if size == 3 and req[0] == 81:
            if self.joined and req[1] == 115:
                return self.streams[0].lookup(req[2])
            if not self.joined and (req[1] == 97 or req[1] == 98):
                return self.streams[Int(req[1]) - 97].lookup(req[2])
        if (
            self.joined
            and size == 2
            and req[0] == 76
            and (req[1] == 97 or req[1] == 98)
        ):
            var i = Int(req[1]) - 97
            return self.cursors[i].pull(self.streams[0], self.filters[i])
        return [82]


def main() raises:
    var args = argv()
    if len(args) != 5 or (args[2] != "split" and args[2] != "joined"):
        raise Error("usage: endpoint SOCKET split|joined FILTER_A FILTER_B")
    var broker = Broker(args[2] == "joined", args[3], args[4])
    serve[Broker, Broker.dispatch](broker, String(args[1], "\0"))
