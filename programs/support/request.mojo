"""One request on a supervisor-owned connected socket (fd 0); raw reply on stdout."""
from std.ffi import c_int, external_call
from std.sys import argv
from moeqio.messaging.nats_control import leading_ping_bytes, PING, PONG
from moeqio.messaging.nats_wire import (
    encode_pub,
    decode_msg,
    MAX_BODY,
    MAX_LINE,
)


def send(fd: Int, b: Span[UInt8, _]) raises:
    var pos = 0
    while pos < len(b):
        var n = external_call["write", Int](
            c_int(fd), b.unsafe_ptr().unsafe_offset(pos), len(b) - pos
        )
        if n <= 0:
            raise Error("write failed")
        pos += n


def greeting() raises -> String:
    var data = List[UInt8]()
    while len(data) < 4096:
        var b = UInt8(0)
        if external_call["read", Int](c_int(0), Pointer(to=b), 1) != 1:
            raise Error("missing INFO")
        if b == 10 and data and data[len(data) - 1] == 13:
            return String(unsafe_from_utf8=data)
        if (b < 32 and b != 13) or b > 126:
            raise Error("invalid INFO")
        data.append(b)
    raise Error("oversized INFO")


def main() raises:
    var a = argv()
    if len(a) != 6:
        raise Error("request SERVER_ID SUBJECT FILE INBOX EXPECTED_MSG_SUBJECT")
    var info = greeting()
    if not info.startswith("INFO ") or not info.__contains__(
        String('"server_id":"') + a[1] + '"'
    ):
        raise Error("unexpected server")
    var file = open(a[3], "r")
    var body = file.read_bytes(MAX_BODY + 1)
    var pub = encode_pub(String(a[2]), Span(body), String(a[4]))
    var setup = (
        String('CONNECT {"verbose":false,"pedantic":true}\r\nSUB ')
        + a[4]
        + " 1\r\n"
    )
    send(0, setup.as_bytes())
    send(0, Span(pub))
    var frame = List[UInt8]()
    var chunk = List[UInt8](length=1024, fill=0)
    while len(frame) < MAX_BODY + MAX_LINE + 4:
        var n = external_call["read", Int](
            c_int(0),
            chunk.unsafe_ptr(),
            min(len(chunk), MAX_BODY + MAX_LINE + 4 - len(frame)),
        )
        if n < 0:
            raise Error("socket read failed")
        frame.extend(Span(chunk)[:n])
        var consumed = leading_ping_bytes(Span(frame))
        if consumed:
            var pong = String(PONG)
            for _ in range(0, consumed, PING.byte_length()):
                send(0, pong.as_bytes())
            frame = List[UInt8](Span(frame)[consumed:])
        try:
            var msg = decode_msg(Span(frame))
            if msg.sid != "1" or msg.subject != a[5]:
                raise Error("uncorrelated reply")
            send(1, Span(msg.payload))
            return
        except e:
            if n == 0 or String(e) not in (
                "truncated line",
                "truncated payload",
                "truncated terminator",
            ):
                raise e^
    raise Error("frame limit exceeded")
