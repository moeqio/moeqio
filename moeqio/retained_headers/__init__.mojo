"""Read one retained sequence from a loopback JetStream broker."""
from moeqio.binary_request import binary_request, RequestResult
from moeqio.codec.base64_decode import decode_base64
from moeqio.live_stored_message import _parse, _has, _field, _ascii
from moeqio.messaging.nats_headers import Header, MAX_HEADERS, _line, _text
from moeqio.messaging.nats_wire import MAX_BODY, _subject


@fieldwise_init
struct LookupResult(Movable):
    """Lookup result with kind, subject, sequence, payload, headers."""

    comptime FOUND = 1
    """Found for LookupResult."""
    comptime MISSING = 2
    """Missing for LookupResult."""
    comptime UNAVAILABLE = 3
    """Unavailable for LookupResult."""
    var kind: Int
    """Kind for LookupResult."""
    var subject: String
    """Subject for LookupResult."""
    var sequence: Int
    """Sequence for LookupResult."""
    var payload: List[UInt8]
    """Payload for LookupResult."""
    var headers: List[Header]
    """Headers for LookupResult."""

    @staticmethod
    def _absent(kind: Int) -> Self:
        return Self(kind, String(), 0, List[UInt8](), List[Header]())


def _headers(data: Span[UInt8, _]) raises -> List[Header]:
    var fields = List[Header]()
    if not _has(data, "/message/hdrs"):
        return fields^
    var encoded = _ascii(_field(data, "/message/hdrs"))
    var bytes = decode_base64(encoded.as_bytes(), MAX_BODY, MAX_HEADERS)
    var block = Span(bytes)
    var end = _line(block, 0, MAX_HEADERS)
    if _text(block[:end]) != "NATS/1.0":
        raise Error("expected application header block")
    var pos = end + 2
    while True:
        end = _line(block, pos, MAX_HEADERS)
        if pos == end:
            if end + 2 != len(block):
                raise Error("trailing header bytes")
            break
        var sep = pos
        while sep < end and block[sep] != 58:
            if block[sep] == 32:
                raise Error("invalid header name")
            sep += 1
        if sep == pos or sep == end:
            raise Error("invalid header field")
        var value = sep + 1
        while value < end and block[value] == 32:
            value += 1
        fields.append(Header(_text(block[pos:sep]), _text(block[value:end])))
        pos = end + 2
    return fields^


def lookup(
    port: Int, stream: String, sequence: Int, budget_ms: Int
) raises -> LookupResult:
    """Call inside a task_scope child. Invalid caller arguments raise before I/O.

    Args:
        port: Port (Int).
        stream: Stream (String).
        sequence: Sequence (Int).
        budget_ms: Budget ms (Int).

    Returns:
        The LookupResult result of `lookup`.

    Raises:
        Reported failures include: invalid lookup arguments; expected an ASCII stream identifier.
    """
    if (
        sequence < 1
        or not stream
        or not (1 <= port <= 65535 and 1 <= budget_ms <= 60000)
    ):
        raise Error("invalid lookup arguments")
    for byte in stream.as_bytes():
        var c = Int(byte)
        if not (65 <= (c & 223) <= 90 or 48 <= c <= 57 or c == 45 or c == 95):
            raise Error("expected an ASCII stream identifier")
    var api = String("$JS.API.STREAM.MSG.GET.") + stream
    _subject(api)
    var query = String('{"seq":', sequence, "}")
    try:
        var reply = binary_request(port, api, query.as_bytes(), budget_ms)
        if reply.kind == RequestResult.REPLY:
            var data = Span(reply.payload)
            var record = _parse(data, sequence)
            if record.kind == record.MISSING:
                return LookupResult._absent(LookupResult.MISSING)
            var headers = _headers(data)
            return LookupResult(
                LookupResult.FOUND,
                record.subject.copy(),
                record.sequence,
                record.payload.copy(),
                headers^,
            )
    except:
        pass
    return LookupResult._absent(LookupResult.UNAVAILABLE)
