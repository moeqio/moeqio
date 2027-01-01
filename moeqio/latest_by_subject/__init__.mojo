"""Read the latest retained record for one literal subject without a consumer."""
from moeqio.binary_request import binary_request, RequestResult
from moeqio.live_stored_message import LookupResult, _field, _has, _parse
from moeqio.messaging.nats_wire import _subject
from moeqio.net.loop_client import loop_deadline_ms


def _get(
    port: Int, api: String, query: String, subject: String, deadline: Int
) raises -> LookupResult:
    var remaining = (deadline - loop_deadline_ms(0)) // 1_000_000
    if remaining < 1:
        raise Error("lookup deadline elapsed")
    var reply = binary_request(port, api, query.as_bytes(), remaining)
    if reply.kind != RequestResult.REPLY:
        raise Error("lookup did not receive a reply")
    var data = Span(reply.payload)
    # Reuse the exact-GET decoder, including its broker error mapping.
    var sequence = 0
    if not _has(data, "/error"):
        sequence = Int(String(from_utf8=_field(data, "/message/seq")))
        if sequence < 1:
            raise Error("invalid retained sequence")
    var result = _parse(data, sequence)
    if result.kind == LookupResult.FOUND and result.subject != subject:
        raise Error("wrong retained subject")
    return result^


def _api(
    port: Int, stream: String, subject: String, budget_ms: Int
) raises -> String:
    _subject(subject)
    if not stream or not (1 <= port <= 65535 and 1 <= budget_ms <= 60000):
        raise Error("invalid lookup arguments")
    for byte in stream.as_bytes():
        var c = Int(byte)
        if not (65 <= (c & 223) <= 90 or 48 <= c <= 57 or c == 45 or c == 95):
            raise Error("expected an ASCII stream identifier")
    var api = String("$JS.API.STREAM.MSG.GET.") + stream
    _subject(api)
    return api^


def _escaped(subject: String) -> String:
    # Literal NATS subjects are printable ASCII but can contain JSON delimiters.
    return subject.replace("\\", "\\\\").replace('"', '\\"')


def _next(
    port: Int,
    api: String,
    subject: String,
    escaped: String,
    cursor: Int,
    deadline: Int,
) raises -> LookupResult:
    var query = String('{"next_by_subj":"', escaped, '","seq":', cursor, "}")
    var record = _get(port, api, query, subject, deadline)
    if record.kind == LookupResult.FOUND and record.sequence < cursor:
        raise Error("retained sequence below cursor")
    return record^


def lookup_at_or_after(
    port: Int, stream: String, subject: String, cursor: Int, budget_ms: Int
) raises -> LookupResult:
    """Read once, starting at the positive inclusive stream sequence.

    Args:
        port: Port (Int).
        stream: Stream (String).
        subject: Subject (String).
        cursor: Cursor (Int).
        budget_ms: Budget ms (Int).

    Returns:
        The LookupResult result of `lookup_at_or_after`.

    Raises:
        Reported failures include: expected a positive stream sequence.
    """
    if cursor < 1:
        raise Error("expected a positive stream sequence")
    var api = _api(port, stream, subject, budget_ms)
    try:
        return _next(
            port,
            api,
            subject,
            _escaped(subject),
            cursor,
            loop_deadline_ms(budget_ms),
        )
    except:
        return LookupResult._absent(LookupResult.UNAVAILABLE)


def lookup_latest(
    port: Int, stream: String, subject: String, budget_ms: Int
) raises -> LookupResult:
    """Call inside a task_scope child. Invalid caller arguments raise before I/O.

    Args:
        port: Port (Int).
        stream: Stream (String).
        subject: Subject (String).
        budget_ms: Budget ms (Int).

    Returns:
        The LookupResult result of `lookup_latest`.

    Raises:
        Propagates errors from the underlying latest by subject operations.
    """
    var api = _api(port, stream, subject, budget_ms)
    var escaped = _escaped(subject)
    var query = String('{"last_by_subj":"', escaped, '"}')
    try:
        var deadline = loop_deadline_ms(budget_ms)
        var last = _get(port, api, query, subject, deadline)
        if last.kind == LookupResult.FOUND:
            return last^
        # v2.9.10 file storage can report no last record after deletion even
        # though older records remain. Walk only this subject, never the tail.
        var cursor = 1
        while True:
            var record = _next(port, api, subject, escaped, cursor, deadline)
            if record.kind == LookupResult.MISSING:
                return last^
            if record.sequence == Int.max:
                return record^
            cursor = record.sequence + 1
            last = record^
    except:
        return LookupResult._absent(LookupResult.UNAVAILABLE)
