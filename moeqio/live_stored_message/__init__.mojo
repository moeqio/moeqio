"""Read one retained sequence from a loopback JetStream broker."""
from moeqio.binary_request import binary_request, RequestResult
from moeqio.codec.base64_decode import decode_base64
from moeqio.codec.json_check import json_pointer, _Parser
from moeqio.messaging.nats_wire import MAX_BODY, _subject


@fieldwise_init
struct LookupResult(Movable):
    """Lookup result with kind, subject, sequence, payload."""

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

    @staticmethod
    def _absent(kind: Int) -> Self:
        return Self(kind, String(), 0, List[UInt8]())


def _field[
    o: Origin[mut=False]
](data: Span[UInt8, o], path: StringSpan) raises -> Span[UInt8, o]:
    var bounds = json_pointer(data, MAX_BODY, 16, path)
    return data[bounds[0] : bounds[1]]


def _has(data: Span[UInt8, _], path: StringSpan) raises -> Bool:
    try:
        _ = _field(data, path)
        return True
    except e:
        if String(e) == "JSON Pointer target not found":
            return False
        raise e^


def _ascii(raw: Span[UInt8, _]) raises -> String:
    # _field validated the entire document, including string escape boundaries.
    var p = _Parser(raw, 0)
    if not p.eat(34):
        raise Error("expected JSON string")
    var bytes = List[UInt8]()
    while not p.eat(34):
        var c: Int
        if p.eat(92):
            c = p.escape()
        else:
            c = p.peek()
            p.pos += 1
        if c > 127:
            raise Error("expected ASCII")
        bytes.append(UInt8(c))
    return String(unsafe_from_utf8=bytes)


def _parse(data: Span[UInt8, _], seq: Int) raises -> LookupResult:
    if (
        _ascii(_field(data, "/type"))
        != "io.nats.jetstream.api.v1.stream_msg_get_response"
    ):
        raise Error("unexpected response type")
    if _has(data, "/error"):
        if (
            not _has(data, "/message")
            and String(from_utf8=_field(data, "/error/code")) == "404"
            and String(from_utf8=_field(data, "/error/err_code")) == "10037"
        ):
            return LookupResult._absent(LookupResult.MISSING)
        raise Error("broker did not return the record")
    if String(from_utf8=_field(data, "/message/seq")) != String(seq):
        raise Error("wrong stored sequence")
    var subject = _ascii(_field(data, "/message/subject"))
    _subject(subject)
    # JetStream omits data for a retained zero-byte message.
    var payload = List[UInt8]()
    if _has(data, "/message/data"):
        var encoded = _ascii(_field(data, "/message/data"))
        payload = decode_base64(encoded.as_bytes(), MAX_BODY, MAX_BODY)
    return LookupResult(LookupResult.FOUND, subject^, seq, payload^)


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
            return _parse(Span(reply.payload), sequence)
    except:
        pass
    return LookupResult._absent(LookupResult.UNAVAILABLE)