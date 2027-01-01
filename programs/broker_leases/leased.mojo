from std.ffi import c_int, external_call
from std.sys import argv
from packet_host import serve
from server import Broker


struct Slot(Movable):
    var seq: UInt8
    var expires: Int
    var token: List[UInt8]

    def __init__(out self):
        self.seq = 0
        self.expires = 0
        self.token = List[UInt8](length=16, fill=0)

    def request(
        mut self, mut broker: Broker, req: List[UInt8], size: Int, interval: Int
    ) raises -> List[UInt8]:
        var now = external_call["lease_now_ms", Int]()
        if now < 0:
            raise Error("monotonic clock failed")
        if now >= self.expires:
            self.seq = 0
        if req[0] == 67 and size == 2:  # C: claim the oldest unsettled
            if self.seq:
                return [78]
            var pull: List[UInt8] = [76, req[1]]
            var records = broker.dispatch(pull, 2)
            if len(records) == 1:
                return [78]
            if external_call["getrandom", Int](
                self.token.unsafe_ptr(), len(self.token), c_int(0)
            ) != len(self.token):
                raise Error("receipt generation failed")
            self.seq = records[1]
            self.expires = now + interval
            var reply: List[UInt8] = [68, self.seq, records[2]]
            reply.extend(Span(self.token))
            reply.extend(records[3 : 3 + Int(records[2])])
            return reply^
        if req[0] == 75 and size == 19 and self.seq and req[2] == self.seq:
            for i in range(16):
                if self.token[i] != req[3 + i]:
                    return [82]
            var ack: List[UInt8] = [83, req[1], self.seq]
            var result = broker.dispatch(ack, 3)
            if result[0] == 65:
                self.seq = 0
            return result^
        return [82]


struct LeasedBroker(Movable):
    var journal: Broker
    var alpha: Slot
    var beta: Slot
    var interval: Int

    def __init__(out self, interval: Int) raises:
        self.journal = Broker()
        self.alpha = Slot()
        self.beta = Slot()
        self.interval = interval

    def dispatch(mut self, req: List[UInt8], size: Int) raises -> List[UInt8]:
        if req[0] == 80 or (req[0] == 71 and size == 2):
            return self.journal.dispatch(req, size)
        if size >= 2 and (req[0] == 67 or req[0] == 75):
            if req[1] == 97:
                return self.alpha.request(
                    self.journal, req, size, self.interval
                )
            if req[1] == 98:
                return self.beta.request(self.journal, req, size, self.interval)
        return [82]


def main() raises:
    if len(argv()) != 3:
        raise Error("usage: leased ABSTRACT_SOCKET_NAME LEASE_MS")
    var interval = Int(argv()[2])
    if interval <= 0 or interval > 2147483647:
        raise Error("interval outside 1..2147483647 ms")
    var broker = LeasedBroker(interval)
    var name = String(argv()[1], "\0")
    serve[LeasedBroker, LeasedBroker.dispatch](broker, name)
