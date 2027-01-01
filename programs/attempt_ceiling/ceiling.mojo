from std.ffi import c_int, external_call
from consume import locked, snapshot
from leased import LeasedBroker, Slot
from lookup import retained
from probe import SLOTS
from returnable import dispatch as lease_dispatch
from server import Broker, append, sync

comptime LIMIT = 2


struct Attempts(Movable):
    var fd: c_int
    var counts: List[UInt8]
    var offset: Int

    def __init__(out self, path: String, count: Int) raises:
        self.fd = locked(path, 2)
        var data = snapshot(self.fd, 4 + LIMIT * SLOTS)
        var header: List[UInt8] = [65, 67, 1, LIMIT]
        if len(data) < 4 or data[:4] != header:
            raise Error("invalid attempt store header")
        self.counts = List[UInt8](length=SLOTS + 1, fill=0)
        for i in range(4, len(data)):
            var seq = data[i]
            if not seq or Int(seq) > count or self.counts[Int(seq)] >= LIMIT:
                raise Error("invalid attempt history")
            self.counts[Int(seq)] += 1
        self.offset = len(data)
        sync(self.fd)

    def claim(
        mut self,
        mut slot: Slot,
        mut journal: Broker,
        consumer: UInt8,
        interval: Int,
    ) raises -> List[UInt8]:
        var now = external_call["lease_now_ms", Int]()
        if now < 0:
            raise Error("monotonic clock failed")
        if slot.seq and now < slot.expires:
            return [78]
        slot.seq = 0
        var pull: List[UInt8] = [76, consumer]
        var records = journal.dispatch(pull, 2)
        var pos = 1
        while pos < len(records):
            var seq = records[pos]
            var length = records[pos + 1]
            var end = pos + 2 + Int(length)
            if self.counts[Int(seq)] < LIMIT:
                if external_call["getrandom", Int](
                    slot.token.unsafe_ptr(), len(slot.token), c_int(0)
                ) != len(slot.token):
                    raise Error("receipt generation failed")
                # Commit before exposing the delivery, including on a lost reply.
                var one: List[UInt8] = [seq]
                append(self.fd, self.offset, one)
                self.offset += 1
                self.counts[Int(seq)] += 1
                slot.seq = seq
                slot.expires = now + interval
                var reply: List[UInt8] = [
                    68,
                    seq,
                    self.counts[Int(seq)],
                    length,
                ]
                reply.extend(Span(slot.token))
                reply.extend(records[pos + 2 : end])
                return reply^
            pos = end
        return [78]


struct CappedBroker(Movable):
    var base: LeasedBroker
    var alpha: Attempts
    var beta: Attempts

    def __init__(out self, interval: Int) raises:
        self.base = LeasedBroker(interval)
        self.alpha = Attempts("alpha.attempts-v1", self.base.journal.count)
        self.beta = Attempts("beta.attempts-v1", self.base.journal.count)

    def dispatch(mut self, req: List[UInt8], size: Int) raises -> List[UInt8]:
        if req[0] == 67:
            if size == 2:
                if req[1] == 97:
                    return self.alpha.claim(
                        self.base.alpha,
                        self.base.journal,
                        req[1],
                        self.base.interval,
                    )
                if req[1] == 98:
                    return self.beta.claim(
                        self.base.beta,
                        self.base.journal,
                        req[1],
                        self.base.interval,
                    )
            return [82]
        if req[0] == 81 and size == 2 and req[1]:
            return retained(self.base.journal.data, req[1])
        return lease_dispatch(self.base, req, size)
