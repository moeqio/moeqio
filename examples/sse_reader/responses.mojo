from std.sys import argv
from moeqio.sse_https import stream_events
from moeqio.http_stream import StreamRequest
from moeqio.sse_reader import Outcome, SseReader, SseEvent
from moeqio.codec.object_fields import ObjectFields


def classify(mut allow_done: Bool, event: SseEvent) -> Int:
    if event.data == "[DONE]":
        return Outcome.SUCCESS if allow_done else Outcome.PENDING
    try:
        var fields = ObjectFields(event.data.as_bytes(), 1048576, 64)
        var kind = String()
        while True:
            var item = fields.next()
            if not item:
                break
            var field = item.take()
            if field.name == "type":
                if kind or field.value[0] != 34:
                    return Outcome.INVALID
                kind = String(from_utf8=field.value)
        if not kind:
            return Outcome.INVALID
        if kind == '"response.completed"':
            return Outcome.SUCCESS
        if kind == '"response.failed"':
            return Outcome.FAILED
        if kind == '"response.incomplete"':
            return Outcome.INCOMPLETE
        return Outcome.PENDING
    except:
        return Outcome.INVALID


def main() raises:
    var args = argv()
    var q = StreamRequest(args[1], "POST", args[2])
    q.header("Content-Type", "application/json")
    for byte in StringSpan('{"stream":true}').as_bytes():
        q.body.append(byte)
    var allow_done = False
    var result = stream_events[classify](q^, allow_done, Int(args[3]) if len(args)>3 else -1)
    print(result[0].kind, result[1], result[0].committed)
