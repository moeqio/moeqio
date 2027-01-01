from std.ffi import c_int, external_call
from request import greeting
from moeqio.messaging.nats_control import leading_ping_bytes, PING, PONG
from contract import Adapter, Delivery
from moeqio.messaging.settlement_result import SettlementResult
from moeqio.messaging.nats_wire import (
    Message,
    _subject,
    decode_msg,
    encode_pub,
    MAX_BODY,
    MAX_LINE,
)


def send(fd: Int, data: Span[UInt8, _]) raises:
    var pos = 0
    while pos < len(data):
        var n = external_call["send", Int](
            c_int(fd),
            data.unsafe_ptr().unsafe_offset(pos),
            len(data) - pos,
            c_int(0x4000),
        )
        if n <= 0:
            raise Error("socket send failed")
        pos += n


def receive() raises -> Message:
    var frame = List[UInt8]()
    var chunk = List[UInt8](length=512, fill=0)
    # Keep heartbeat traffic from extending a one-shot receive indefinitely.
    var pings_left = 8
    while len(frame) < MAX_BODY + MAX_LINE + 4:
        var n = external_call["read", Int](
            c_int(0),
            chunk.unsafe_ptr(),
            min(len(chunk), MAX_BODY + MAX_LINE + 4 - len(frame)),
        )
        if n <= 0:
            raise Error("incomplete response")
        frame.extend(Span(chunk)[:n])
        var controls = leading_ping_bytes(Span(frame))
        if controls:
            for _ in range(0, controls, PING.byte_length()):
                if not pings_left:
                    raise Error("heartbeat limit exceeded")
                send(0, String(PONG).as_bytes())
                pings_left -= 1
            frame = List[UInt8](Span(frame)[controls:])
        try:
            var msg = decode_msg(Span(frame))
            if msg.consumed != len(frame):
                raise Error("unexpected trailing frame")
            return msg^
        except e:
            if String(e) not in (
                "truncated line",
                "truncated payload",
                "truncated terminator",
            ):
                raise e^
    raise Error("frame limit exceeded")


@fieldwise_init
struct JetStream(Adapter):
    var identity: String
    var inbox: String

    def pull(self) raises -> Delivery:
        var info = greeting()
        if not info.startswith("INFO ") or not info.__contains__(
            String('"server_id":"') + self.identity + '"'
        ):
            raise Error("wrong broker")
        var inbox = self.inbox.copy()
        if not inbox.startswith("_INBOX."):
            raise Error("missing inbox")
        var confirmation = inbox + ".ack"
        _subject(confirmation)  # encode_pub below checks the pull inbox itself.
        var pull = encode_pub(
            "$JS.API.CONSUMER.MSG.NEXT.S.D",
            String('{"batch":1,"expires":1000000000}').as_bytes(),
            inbox,
        )
        var setup = (
            String('CONNECT {"verbose":false,"pedantic":true}\r\nSUB ')
            + inbox
            + " 1\r\n"
        )
        send(0, setup.as_bytes())
        send(0, Span(pull))
        var delivery = receive()
        var fields = delivery.reply.split(".")
        if (
            delivery.sid != "1"
            or delivery.subject != "events"
            or not delivery.reply.startswith("$JS.ACK.S.D.")
            or len(fields) != 9
        ):
            raise Error("unexpected delivery")
        for i in range(4, 9):
            if not fields[i].byte_length():
                raise Error("missing metadata")
            for c in String(fields[i]).as_bytes():
                if c < 48 or c > 57:
                    raise Error("invalid delivery metadata")
        return Delivery(
            String("js.S.D.", fields[5]),
            String(from_utf8=Span(delivery.payload)),
            delivery.reply.copy(),
        )

    def ack(self, item: Delivery) -> SettlementResult:
        var confirmation = self.inbox + ".ack"
        try:
            var ack = encode_pub(
                item.token, String("+ACK").as_bytes(), confirmation
            )
            send(0, (String("SUB ") + confirmation + " 2\r\n").as_bytes())
            send(0, Span(ack))
            var reply = receive()
            if (
                reply.sid == "2"
                and reply.subject == confirmation
                and not reply.reply
                and not reply.payload
            ):
                return SettlementResult.confirmed
        except:
            pass
        return SettlementResult.unknown
