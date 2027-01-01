from std.sys import argv
from leased import LeasedBroker
from lookup import retained
from packet_host import serve
from returnable import dispatch


struct CombinedBroker(Movable):
    var leases: LeasedBroker
    var max_msgs: Int

    def __init__(out self, interval: Int, max_msgs: Int) raises:
        self.leases = LeasedBroker(interval)
        self.max_msgs = max_msgs

    def publish(mut self, packet: List[UInt8], size: Int) raises -> List[UInt8]:
        if self.leases.journal.count >= self.max_msgs:
            return [82]
        return self.leases.journal.dispatch(packet, size)


def combined(
    mut broker: CombinedBroker, req: List[UInt8], size: Int
) raises -> List[UInt8]:
    if req[0] == 80:
        return broker.publish(req, size)
    if req[0] == 81:  # Q: read the live, locked journal image
        if size == 2 and req[1] != 0:
            return retained(broker.leases.journal.data, req[1])
        return [82]
    if req[0] == 84:  # T expected-tail payload
        if size < 2:
            return [82]
        if Int(req[1]) != broker.leases.journal.count:
            return [83]  # stale
        var publish: List[UInt8] = [80]
        publish.extend(req[2:size])
        return broker.publish(publish, size - 1)
    return dispatch(broker.leases, req, size)


def main() raises:
    if len(argv()) != 3 and (len(argv()) != 5 or argv()[3] != "--max-msgs"):
        raise Error(
            "usage: combined ABSTRACT_SOCKET_NAME LEASE_MS [--max-msgs N]"
        )
    var interval = Int(argv()[2])
    if interval <= 0 or interval > 2147483647:
        raise Error("interval outside 1..2147483647 ms")
    var max_msgs = 8
    if len(argv()) == 5:
        max_msgs = Int(argv()[4])
        if max_msgs < 1 or max_msgs > 8:
            raise Error("max-msgs outside 1..8 records")
    var broker = CombinedBroker(interval, max_msgs)
    var name = String(argv()[1], "\0")
    serve[CombinedBroker, combined](broker, name)
