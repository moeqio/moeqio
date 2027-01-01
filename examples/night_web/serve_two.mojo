"""Two one-shot connection workers, one listening socket, one executor thread."""
from std.ffi import c_int, external_call
from moeqio.task_scope import task_scope
from moeqio.http_wire import RequestDecoder
from moeqio.router import Router
from dispatch_wire import dispatch_wire
from serve_one import handle_route


def mark(label: String, number: Int):
    var line = String(label, " ", number, "\n")
    var data = line.as_bytes()
    _ = external_call["write", Int](c_int(1), data.unsafe_ptr(), len(data))


def wait_ready(fd: Int, writing: Int) raises:
    if external_call["ms_wait_fd", Int](fd, writing) != 1:
        raise Error("socket wait cancelled or failed")


def exchange(fd: Int) raises:
    var decoder = RequestDecoder(256, 64, allow_server_options=False)
    var chunk = List[UInt8](length=32, fill=0)
    var partial = False
    while True:
        var n = external_call["net_read", Int](
            fd, chunk.unsafe_ptr(), len(chunk)
        )
        if n == -2:
            if partial:
                mark("PARK", Int(external_call["gettid", c_int]()))
            wait_ready(fd, 0)
            continue
        if n < 0:
            raise Error("socket read failed")
        if n == 0 or decoder.feed(Span(chunk)[:n]):
            break
        partial = True
    var request = decoder^.finish()
    var router = Router()
    router.register("POST", "/items/{id}", 17)
    router.register("GET", "/sample", 18)
    var response = dispatch_wire(router, request, handle_route, 64)
    mark("RESPONSE", Int(external_call["gettid", c_int]()))
    var sent = 0
    while sent < len(response):
        var n = external_call["net_write", Int](
            fd, response.unsafe_ptr().unsafe_offset(sent), len(response) - sent
        )
        if n == -2:
            wait_ready(fd, 1)
        elif n <= 0:
            raise Error("socket write failed")
        else:
            sent += n


def accept_one(var listener: Int) raises:
    var fd = external_call["net_accept", Int](listener)
    while fd == -2:
        wait_ready(listener, 0)
        fd = external_call["net_accept", Int](listener)
    if fd < 0:
        raise Error("accept failed")
    try:
        exchange(fd)
    finally:
        external_call["net_close", NoneType](fd)


def main() raises:
    var listener = external_call["net_listen", Int]()
    if listener < 0:
        raise Error("loopback listen failed")
    try:
        mark("PORT", external_call["net_port", Int](listener))
        with task_scope() as tasks:
            for _ in range(2):
                if tasks.spawn(accept_one, listener):
                    raise Error("connection worker rejected")
    finally:
        external_call["net_close", NoneType](listener)
