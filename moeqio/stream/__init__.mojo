"""Single-threaded, bounded Linux loopback HTTP/1.1 service."""
from std.ffi import external_call, c_int
from moeqio.app import App
from moeqio.api import ChunkSource, StreamReply
from moeqio.router import RouteResult
from moeqio.http_wire import RequestDecoder, WireRequest
from moeqio.stream_writer import StreamWriter
from moeqio.stream_wire import StreamingResponse
from ._pump import Pump, READY, FAILED, DONE


def monotonic_ms() -> Int:
    """Read the Linux monotonic clock used for producer readiness.

    Returns:
        Milliseconds since an unspecified origin or -1 on error.
    """
    return external_call["mq_stream_now", Int]()


struct _Socket(Movable):
    var fd: Int

    def __init__(out self, fd: Int):
        self.fd = fd

    def __deinit__(deinit self):
        _ = external_call["close", c_int](c_int(self.fd))


struct _Peer[S: ChunkSource](Movable):
    var sock: _Socket
    var decoder: Optional[RequestDecoder]
    var reply: Optional[StreamReply[Self.S]]
    var framing: StreamingResponse
    var queue: StreamWriter
    var pump: Pump
    var reading_until: Int

    def __init__(out self, fd: Int, now: Int, lifetime: Int) raises:
        self.sock = _Socket(fd)
        self.decoder = RequestDecoder(16384, 65536)
        self.reply = None
        self.framing = StreamingResponse()
        self.queue = StreamWriter(1, 16400)
        self.pump = Pump(fd, now, now + lifetime, 0, 0, 16384)
        self.reading_until = now + 5000

    def interests(self, now: Int) -> Int:
        if self.decoder:
            return 8193
        if not self.queue.flush() or self.reply.value()._source.value().ready(now):
            return 8196
        return 8192

    def enqueue(mut self, data: List[UInt8]) raises:
        if not self.queue.offer(Span(data)):
            raise Error("stream slot busy")

    def advance[T: Movable](mut self, events: Int, now: Int, mut buf: List[UInt8], app: App, mut state: T, handler: def(mut T, RouteResult, WireRequest) raises thin -> StreamReply[Self.S]) raises -> Bool:
        if self.pump.observe(events) != READY or self.pump.tick(now, True) != READY:
            return False
        if self.decoder:
            if now >= self.reading_until:
                return False
            if not (events & 1):
                return True
            var n = external_call["mq_stream_recv", Int](c_int(self.sock.fd), buf.unsafe_ptr(), len(buf))
            if n <= 0:
                return n == -11 or n == -4
            var decoder = self.decoder.take()
            if not decoder.feed(Span(buf)[:n]):
                self.decoder = decoder^
                return True
            var request = decoder^.finish()
            var reply = app.dispatch_stream(request, state, handler)
            if reply.fixed_wire:
                var wire = reply.fixed_wire.take()
                self.queue = StreamWriter(1, len(wire))
                self.enqueue(wire)
                self.queue.finish()
            else:
                if reply.content_type.byte_length() > 4096:
                    raise Error("media type too long")
                self.framing = StreamingResponse(reply.content_type, head_only=reply.head_only, close=True)
                var head = self.framing.head()
                self.enqueue(head)
                if reply.head_only:
                    self.queue.finish()
            self.reply = reply^
        elif self.queue.flush():
            if not (events & 4):
                return True
            var reply = self.reply.take()
            if not reply._source.value().ready(now):
                self.reply = reply^
                return True
            var payload = reply.next_chunk(16384)
            self.reply = reply^
            if payload:
                var chunk = self.framing.chunk(payload.value())
                self.enqueue(chunk)
            else:
                var end = self.framing.end()
                self.enqueue(end)
                self.queue.finish()
        if not self.pump.blocked:
            var step = self.pump.drain(self.queue.peek(), now)
            if step.accepted > 0:
                self.queue.consume(step.accepted)
        if self.queue.finished():
            self.pump.stop(DONE)
        return self.pump.reason == READY

    def retire(mut self):
        self.pump.stop(FAILED)
        if self.pump.take_cancel():
            _ = self.queue.cancel()
            _ = self.framing.abort()
        self.reply = None
        self.pump.ack()
        _ = self.pump.take_cleanup()


def serve[S: ChunkSource, T: Movable](app: App, port: Int, mut state: T, handler: def(mut T, RouteResult, WireRequest) raises thin -> StreamReply[S], *, lifetime_ms: Int = 300000) raises:
    """Serve one HTTP/1.1 request per connection on Linux IPv4 loopback.

    Parameters:
        S: Owned producer with nonblocking readiness and pulls.
        T: Application state shared by sequential handler calls.

    Args:
        app: Registered routes and fixed body budget.
        port: Local port, 1 through 65535.
        state: Borrowed for the loop lifetime.
        handler: Nonblocking matched route callback. Errors close only that peer.
        lifetime_ms: Absolute lifetime from accept, 1 ms through one day.

    Raises:
        Invalid configuration or listener, poll or clock failure. Runs until stopped externally.
    """
    if not (1 <= port <= 65535 and 1 <= lifetime_ms <= 86400000):
        raise Error("invalid port or lifetime")
    var fd = external_call["mq_stream_listen", Int](c_int(port))
    if fd < 0:
        raise Error("listen failed")
    var listener = _Socket(fd)
    var peers = List[_Peer[S]]()
    var buf = List[UInt8](length=4096, fill=0)
    var fds = List[Int](length=129, fill=0)
    var events = List[Int](length=129, fill=0)
    while True:
        var now = monotonic_ms()
        if now < 0:
            raise Error("clock failed")
        fds[0] = listener.fd if len(peers) < 128 else -1
        events[0] = 1
        for i in range(len(peers)):
            fds[i+1] = peers[i].sock.fd
            events[i+1] = peers[i].interests(now)
        var count = external_call["mq_stream_poll", Int](fds.unsafe_ptr(), events.unsafe_ptr(), len(peers)+1, c_int(10))
        if count == -4:
            continue
        if count < 0 or events[0] & 56:
            raise Error("poll failed")
        now = monotonic_ms()
        if now < 0:
            raise Error("clock failed")
        var total = len(peers)
        for j in range(total):
            var i = total - 1 - j
            var keep: Bool
            try:
                keep = peers[i].advance(events[i+1], now, buf, app, state, handler)
            except:
                keep = False
            if not keep:
                peers[i].retire()
                _ = peers.pop(i)
        if events[0] & 1:
            var peer = external_call["mq_stream_accept", Int](c_int(listener.fd))
            if peer >= 0:
                peers.append(_Peer[S](peer, now, lifetime_ms))
            elif peer != -11 and peer != -4 and peer != -103:
                raise Error("accept failed")
