from contract import Adapter, Delivery
from native import Native
from moeqio.messaging.settlement_result import SettlementResult


@fieldwise_init
struct WorkQueue(Adapter):
    var transport: Native
    var sequence: UInt8

    def pull(self) raises -> Delivery:
        var packet: List[UInt8] = [68, self.sequence]  # D
        var reply = self.transport.exchange(Span(packet))
        if (
            len(reply) < 2
            or len(reply) > 34
            or reply[0] != 86
            or reply[1] != self.sequence
        ):
            raise Error("expected selected work-queue delivery")
        var seq = String(Int(self.sequence))
        return Delivery(
            String("workqueue.", seq), String(from_utf8=Span(reply)[2:]), seq^
        )

    def ack(self, item: Delivery) -> SettlementResult:
        try:
            var seq = UInt8(Int(item.token))
            var packet: List[UInt8] = [75, seq]  # K
            var reply = self.transport.exchange(Span(packet))
            if len(reply) == 2 and reply[0] == 83 and reply[1] == seq:
                return SettlementResult.confirmed
            if len(reply) == 1 and reply[0] == 82:
                return SettlementResult.rejected
        except:
            pass
        return SettlementResult.unknown
