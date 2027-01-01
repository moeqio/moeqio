from std.ffi import c_int, external_call
from std.sys import argv
from packet_host import serve
from leased import LeasedBroker, Slot


def return_claim(mut slot: Slot, req: List[UInt8]) raises -> List[UInt8]:
    var now = external_call["lease_now_ms", Int]()
    if now < 0:
        raise Error("monotonic clock failed")
    if not slot.seq or now >= slot.expires or req[2] != slot.seq:
        return [82]
    for i in range(len(slot.token)):
        if req[3 + i] != slot.token[i]:
            return [82]
    slot.seq = 0  # Free this durable's credit; do not dispatch a settlement.
    return [85, req[2]]


def dispatch(
    mut broker: LeasedBroker, req: List[UInt8], size: Int
) raises -> List[UInt8]:
    if req[0] != 85:  # U: return an unsettled delivery
        return broker.dispatch(req, size)
    if size == 19:
        if req[1] == 97:
            return return_claim(broker.alpha, req)
        if req[1] == 98:
            return return_claim(broker.beta, req)
    return [82]


def main() raises:
    if len(argv()) != 3:
        raise Error("usage: returnable ABSTRACT_SOCKET_NAME LEASE_MS")
    var interval = Int(argv()[2])
    if interval <= 0 or interval > 2147483647:
        raise Error("interval outside 1..2147483647 ms")
    var broker = LeasedBroker(interval)
    var name = String(argv()[1], "\0")
    serve[LeasedBroker, dispatch](broker, name)
