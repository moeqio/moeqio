"""Stream-wide conditional JetStream append on a fresh caller-owned socket."""
from moeqio.binary_request import _fresh_inbox
from moeqio.messaging.nats_headers import Header
from moeqio.messaging.nats_hpub import encode_hpub
from moeqio.stream_cas import AppendResult, _ack, _hello, _send


def append_if_stream_last(
    fd: Int,
    stream: String,
    subject: String,
    expected: UInt64,
    body: Span[UInt8, _],
) raises -> AppendResult:
    """Compare the last sequence across the whole stream; never replay.

    Args:
        fd: Fd (Int).
        stream: Stream (String).
        subject: Subject (String).
        expected: Expected (UInt64).
        body: Body (Span[UInt8, _]).

    Returns:
        The AppendResult result of `append_if_stream_last`.

    Raises:
        Reported failures include: stream required; expected a simple stream name.
    """
    if not stream:
        raise Error("stream required")
    for byte in stream.as_bytes():
        var b = Int(byte)
        if not (
            48 <= b <= 57 or 65 <= b <= 90 or 97 <= b <= 122 or b in (45, 95)
        ):
            raise Error("expected a simple stream name")
    var inbox = _fresh_inbox()
    var headers = List[Header]()
    headers.append(Header("Nats-Expected-Stream", stream.copy()))
    headers.append(Header("Nats-Expected-Last-Sequence", String(expected)))
    var encoded = encode_hpub(subject, headers, body)
    # The shared encoder has no reply argument. Insert the reply token
    # immediately after its validated subject; leave both byte counts intact.
    var split = 5 + subject.byte_length()
    var frame = List[UInt8](Span(encoded)[:split])
    frame.extend((" " + inbox).as_bytes())
    frame.extend(Span(encoded)[split:])
    _hello(fd)
    var setup = (
        String(
            'CONNECT {"verbose":false,"pedantic":true,"headers":true}\r\nSUB '
        )
        + inbox
        + " 1\r\n"
    )
    _send(fd, setup.as_bytes())
    try:
        _send(fd, Span(frame))
        return _ack(fd, inbox, stream)
    except:
        return AppendResult(AppendResult.UNKNOWN, 0)
