from moeqio.api import request_path, query_uint, json_uint
from moeqio.http_wire import RequestDecoder


def main() raises:
    for target in [String("/a"), String("/a?q=4?"), String("/a?")]:
        var decoder = RequestDecoder(4096, 4096)
        var raw = String("GET ", target, " HTTP/1.1\r\nHost: local\r\n\r\n")
        _ = decoder.feed(raw.as_bytes())
        var req = decoder^.finish()
        if request_path(req) != "/a":
            raise Error("path")
        var q = query_uint(req, "q", 0, 9, UInt64(0))
        if target == "/a?q=4?":
            if q.value:
                raise Error("malformed query defaulted")
        elif not q.value or q.value.value() != 0:
            raise Error("missing zero")
        if json_uint(req, "a", 1, 9).code != "unsupported_media":
            raise Error("media")
    print("PASS import path query json")
