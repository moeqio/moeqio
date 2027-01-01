# HTTP streaming and SSE / HTTP 流式响应与服务器发送事件

Linux x86-64, native Mojo 1.3.0 SDK (`MOJO_SDK_ROOT` as in the root README), C compiler for socket ABI only. From the extracted root / 在解压目录下运行，需原生 Mojo 1.3.0 和 C 编译器（仅用于系统调用接口）。

```sh
cc -O2 -c backends/stream/send.c -o stream.o
tools/mojo_env/mojo build -O3 -I . examples/stream/main.mojo -Xlinker stream.o -o hello
./hello 18080
```

In another terminal / 另开终端：`curl -NsS http://127.0.0.1:18080/events`

```text
id: 1
data: Hello / 你好

```

Stop with Ctrl-C. EventSource may reconnect on EOF; close it after receiving the event for one-shot use. / Ctrl-C 停止。浏览器可能自动重连；只需一条消息时请主动关闭 EventSource。

[Caller / 调用示例](main.mojo): `moeqio.stream.serve` calls `App.dispatch_stream` once per decoded request. Return `moeqio.api.stream_reply(source, media)` or `StreamReply[Hello](WebResponse(200, "ok"))` for existing fixed framing (`from moeqio.web_dispatch import WebResponse`). HEAD can call the matched handler but never pulls; start effects inside `next_chunk`. A miss or wrong method skips the handler. Handler effects are not rolled back. / 每次请求只分派一次。可返回流或原有固定响应。HEAD 可以调用处理函数但不会拉取数据；将生产操作放在首次拉取中。路由未匹配或方法错误时不调用处理函数。处理函数的副作用不会回滚。

## Encode SSE / 编码服务器发送事件

[Standalone SSE encoder / 独立 SSE 编码器示例](../event_stream/main.mojo) · `from moeqio.event_stream import EventStream`

Run from the source root / 在源码根目录运行：`tools/mojo_env/mojo run -I . examples/event_stream/main.mojo`

`EventStream.encode` writes a named `news` event with multiline data to stdout in this example. Look for `id: 9`, `retry: 250` and the `: heartbeat` comment. No listener is started. / 本例将含多行数据的 `news` 事件输出到终端，可看到 `id: 9`、`retry: 250` 和心跳注释 `: heartbeat`，不监听端口。 The example also resets the event ID. / 示例还演示了事件 ID 重置。

`moeqio.event_stream.EventStream.encode` limits each complete UTF-8 event to 4096 bytes. A `comment` does not dispatch a message. Check for `"last-event-id"` in `request.headers` before reading `request.headers["last-event-id"]`; the application decides what to replay. / 每条 UTF-8 事件编码后最多 4096 字节。`comment` 可发心跳而不触发消息。先确认请求头中存在小写键 `"last-event-id"`，再读取 `request.headers["last-event-id"]`；应用负责重放。

## Binary download / 二进制下载

Return `stream_reply(source)` for the default `application/octet-stream`. In `next_chunk(limit)`, transfer 1 to `limit` bytes (at most 16384) per pull. Split larger data across pulls; the server frames each chunk. / 返回 `stream_reply(source)` 即使用默认媒体类型 `application/octet-stream`。每次 `next_chunk(limit)` 移交 1 至 `limit` 字节（最多 16384 字节）。大数据分次移交，由服务器分帧。

## Extend the greeting / 扩展问候示例

Keep callbacks nonblocking. For a second event, set `due = moeqio.stream.monotonic_ms() + 1000` after the first pull. Override `ready(now_ms)` (normally true) to return `now_ms >= due` while waiting for the second event. After it, return true so the next pull can return `None` (permanent EOF and a final zero chunk). / 回调不能阻塞。要再发一条事件，首次拉取后设置 `due = moeqio.stream.monotonic_ms() + 1000`。等待第二条时让 `ready(now_ms)`（默认真）返回 `now_ms >= due`。发送后恢复为真，让下一次拉取返回 `None`（永久结束，发送零长度结束块）。

`handler_calls` includes HEAD. For shared counters, pass a `std.memory.ArcPointer[Counters]` as state and store `state.copy()` in the source so it owns a handle after the handler returns. Set `started` and increment starts only on first pull. In `__deinit__`, release started work only if `started` is true. / `handler_calls` 包括 HEAD。共享计数时用 `std.memory.ArcPointer[Counters]` 作状态，在生产者中保存 `state.copy()`，处理函数返回后仍持有句柄。仅首次拉取时设置 `started` 并增加启动计数。`__deinit__` 中仅在 `started` 为真时清理已启动的工作。

One 16400-byte writer slot per stream, plus transient payload and frame; no further pull until local send drains. Local send does not confirm receipt. Fixed replies are buffered separately under the App body cap. Invalid chunks or producer failure after headers close the connection without a success terminator or retry. Disconnect (including read half-close), timeout and failure release the owned producer; put cleanup in its destructor. / 每条流只有一个 16400 字节写入槽，另有临时载荷和帧。发送完毕后才继续拉取，不代表对端已收到。固定响应按应用限制单独缓冲。提交后失败直接断开，不补发结束块或自动重试。断开、超时或失败时释放生产者，请在析构时清理。

IPv4 loopback, HTTP/1.1, one request per socket, 128 peers, 16 KiB request head, 64 KiB request body, 5 s request deadline, 300000 ms default total lifetime from accept. Poll interval up to 10 ms plus callback time. No TLS or keep-alive. / 仅本机 IPv4，每连接一次请求，最多 128 个连接；请求头 16 KiB、请求体 64 KiB，5 秒内读完。默认总寿命 300 秒，轮询等待最多 10 毫秒，另加回调时间。不提供 TLS 或持久连接。
