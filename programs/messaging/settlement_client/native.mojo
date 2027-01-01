from std.ffi import c_int, external_call
from contract import Adapter, Delivery
from moeqio.messaging.settlement_result import SettlementResult


@fieldwise_init
struct Native(Adapter):
    var endpoint: String

    def exchange(self, request: Span[UInt8, _]) raises -> List[UInt8]:
        var name = self.endpoint + "\0"
        var fd = external_call["broker_socket", c_int](
            name.as_bytes().unsafe_ptr(), c_int(0)
        )
        if fd < 0:
            raise Error("native connection failed")
        try:
            if external_call["send", Int](
                fd, request.unsafe_ptr(), len(request), c_int(0x4000)
            ) != len(request):
                raise Error("incomplete packet")
            var reply = List[UInt8](length=273, fill=0)
            var n = external_call["recv", Int](
                fd, reply.unsafe_ptr(), len(reply), c_int(0x20)
            )
            if n <= 0 or n > len(reply):
                raise Error("missing or truncated packet")
            return List(Span(reply)[:n])
        finally:
            _ = external_call["close", c_int](fd)

    def pull(self) raises -> Delivery:
        var reply = self.exchange(String("La").as_bytes())
        if (
            len(reply) < 3
            or reply[0] != 68
            or reply[1] == 0
            or reply[1] > 8
            or reply[2] > 32
            or len(reply) != 3 + Int(reply[2])
        ):
            raise Error("expected one outstanding native record")
        var key = String(Int(reply[1]))
        return Delivery(
            String("native.alpha.", key),
            String(from_utf8=Span(reply)[3:]),
            key^,
        )

    def ack(self, item: Delivery) -> SettlementResult:
        try:
            var seq = UInt8(Int(item.token))
            var packet: List[UInt8] = [83, 97, seq]
            var reply = self.exchange(Span(packet))
            if len(reply) == 2 and reply[0] == 65 and reply[1] == seq:
                return SettlementResult.confirmed
            if len(reply) == 1 and reply[0] == 82:
                return SettlementResult.rejected
        except:
            pass
        return SettlementResult.unknown
