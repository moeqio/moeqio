from std.ffi import c_int, external_call
from consume import line
from probe import MAX_PAYLOAD


def serve[
    T: Movable,
    dispatch: def(mut T, List[UInt8], Int) raises thin -> List[UInt8],
](mut broker: T, name: String) raises:
    var listener = external_call["broker_socket", c_int](
        name.as_bytes().unsafe_ptr(), c_int(1)
    )
    if listener < 0:
        raise Error("listen failed")
    line("ready\n")
    while True:
        var client = external_call["lease_accept", c_int](listener)
        if client < 0:
            raise Error("accept failed")
        try:
            var packet = List[UInt8](length=MAX_PAYLOAD + 1, fill=0)
            var n = external_call["recv", Int](
                client, packet.unsafe_ptr(), len(packet), c_int(0x20)
            )
            if n > 0:
                var reply: List[UInt8] = [82]
                if n <= len(packet):
                    reply = dispatch(broker, packet, n)
                _ = external_call["send", Int](
                    client, reply.unsafe_ptr(), len(reply), c_int(0x4000)
                )
        finally:
            _ = external_call["close", c_int](client)
