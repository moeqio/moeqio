from moeqio.api import ChunkSource, StreamReply, stream_reply
from moeqio.app import App
from moeqio.event_stream import EventStream
from moeqio.http_wire import WireRequest
from moeqio.router import RouteResult
from moeqio.stream import serve
from std.sys import argv


@fieldwise_init
struct Hello(ChunkSource):
    var sent: Bool

    def next_chunk(mut self, limit: Int) raises -> Optional[List[UInt8]]:
        # This single event fits serve's limit. / 此单条事件小于 serve 的上限。
        if self.sent:
            return None
        self.sent = True
        return EventStream().encode("Hello / 你好", id="1")


def handle(
    mut handler_calls: Int, route: RouteResult, request: WireRequest
) raises -> StreamReply[Hello]:
    # Includes HEAD, which never pulls. / 包括 HEAD；HEAD 不拉取数据。
    handler_calls += 1
    return stream_reply(Hello(False), "text/event-stream")


def main() raises:
    # Local HTTP/1.1 only / 仅监听本机。
    var app = App(max_response_body_bytes=4096)
    app.register("GET", "/events", 1)
    var handler_calls = 0
    var port = Int(argv()[1]) if len(argv()) > 1 else 8080
    serve(app, port, handler_calls, handle)
