from std.ffi import c_int, external_call
from dispatch_wire import dispatch_wire
from moeqio.http_wire import RequestDecoder, WireRequest
from moeqio.router import Router, RouteResult


def handle_route(
    result: RouteResult, request: WireRequest
) raises -> List[UInt8]:
    if result.route_id.value() == 18:
        return [0, 255]
    if result.route_id.value() != 17:
        raise Error("unexpected route")
    return request.body.copy()


def main() raises:
    # The foreground fixture supplies one connected peer as stdin/stdout.
    var decoder = RequestDecoder(256, 64, allow_server_options=False)
    var chunk = List[UInt8](length=32, fill=0)
    while True:
        var n = external_call["read", Int](
            c_int(0), chunk.unsafe_ptr(), len(chunk)
        )
        if n < 0:
            raise Error("read failed")
        if n == 0 or decoder.feed(Span(chunk)[:n]):
            break
    var request = decoder^.finish()
    var router = Router()
    router.register("POST", "/items/{id}", 17)
    router.register("GET", "/sample", 18)
    var response = dispatch_wire(router, request, handle_route, 64)
    var sent = 0
    while sent < len(response):
        var n = external_call["write", Int](
            c_int(1),
            response.unsafe_ptr().unsafe_offset(sent),
            len(response) - sent,
        )
        if n <= 0:
            raise Error("write failed")
        sent += n
