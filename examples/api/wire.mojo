from moeqio.api import json_uint
from moeqio.codec.object_fields import ObjectFields
from moeqio.http_wire import RequestDecoder, WireRequest, encode_response


def as_bytes(text: String) -> List[UInt8]:
    var result = List[UInt8]()
    for b in text.as_bytes():
        result.append(b)
    return result^


def apply(mut saved: Int, req: WireRequest, cap: Int) raises -> List[UInt8]:
    if req.method == "GET" or req.method == "HEAD":
        return encode_response(200, as_bytes(String(saved)), cap, req.method == "HEAD")
    if req.method != "POST":
        return as_bytes("HTTP/1.1 405 \r\nAllow: GET, HEAD, POST\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
    if req.headers.get("content-type", "") != "application/json":
        return encode_response(415, [], cap)
    if len(req.body) > 16:
        return encode_response(413, [], cap)
    var n = json_uint(req, "n", 0, 99)
    if not n.value:
        return encode_response(400, [], cap)
    # Exactly one decoded member; json_uint already required n.
    var fields = ObjectFields(Span(req.body), 16, 16)
    _ = fields.next()
    if fields.next():
        return encode_response(400, [], cap)
    var proposed = Int(n.value.value())
    var reply = encode_response(200, as_bytes(String(proposed)), cap)
    saved = proposed
    return reply^


def decode(method: String, body: String, media: String = "application/json") raises -> WireRequest:
    var decoder = RequestDecoder(4096, 4096)
    var raw = String(method, " / HTTP/1.1\r\nHost: local\r\nContent-Type: ", media, "\r\nContent-Length: ", len(body.as_bytes()), "\r\n\r\n", body)
    _ = decoder.feed(raw.as_bytes())
    return decoder^.finish()


def main() raises:
    var saved = 3
    var req = decode("POST", '{"n":17}        ')
    var failed = False
    try:
        _ = apply(saved, req, 1)
    except:
        failed = True
    if not failed or saved != 3:
        raise Error("short budget")
    var frame = String("HTTP/1.1 200 \r\nContent-Length: 2\r\nConnection: close\r\n\r\n")
    if String(from_utf8=apply(saved, req, 2)) != frame + "17" or saved != 17:
        raise Error("exact budget")
    if String(from_utf8=apply(saved, decode("HEAD", ""), 2)) != frame:
        raise Error("head")
    var more = decode("POST", '{"n":4,"x":2}')
    if not json_uint(more, "n", 0, 99).value:
        raise Error("selected key")
    var suffix = String(" \r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
    if String(from_utf8=apply(saved, more, 0)) != "HTTP/1.1 400" + suffix:
        raise Error("strict keys")
    var over = String("12345678901234567")
    if String(from_utf8=apply(saved, decode("POST", over, "text/plain"), 0)) != "HTTP/1.1 415" + suffix:
        raise Error("media first")
    if String(from_utf8=apply(saved, decode("POST", over), 0)) != "HTTP/1.1 413" + suffix or saved != 17:
        raise Error("size before parsing")
    if String(from_utf8=apply(saved, decode("PUT", ""), 0)) != "HTTP/1.1 405 \r\nAllow: GET, HEAD, POST\r\nContent-Length: 0\r\nConnection: close\r\n\r\n":
        raise Error("allow")
    print("PASS strict keys media limit wire HEAD Allow budget commit")
