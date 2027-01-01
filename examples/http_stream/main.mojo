from moeqio.http_stream import StreamRequest, stream_https
from std.sys import argv

def main() raises:
    var a = argv()
    var q = StreamRequest(a[1], "POST", a[2])
    q.header("Authorization", "Bearer fixture")
    q.header("Idempotency-Key", "op1")
    q.body = [0, 255, 10]
    var r = stream_https(q)
    print(r.kind, r.status, r.received, r.header("x-test"))
    if r.kind != "ok":
        raise Error(r.kind)
    with open(a[3], "w") as f:
        f.write_all(Span(r.body))
