from moeqio.event_stream import EventStream


def main() raises:
    # Send a named event and a heartbeat / 发送命名事件和心跳。
    var s = EventStream()
    var frame: List[UInt8] = s.encode("一\r\n\n二\r", name="news", id="9", retry_ms=250)
    # Move frame^ to the writer; here stdout is the sink.
    # 将 frame^ 移交给写入器；本例使用标准输出。
    print(String(from_utf8=Span(frame)), end="")
    var ping = s.heartbeat()
    print(String(from_utf8=Span(ping)), end="")
    var note = s.comment("safe\rdata: hidden")
    print(String(from_utf8=Span(note)), end="")
    var follow = s.encode(" next")
    print(String(from_utf8=Span(follow)), end="")
    var reset = s.encode("", id="")
    print(String(from_utf8=Span(reset)), end="")
