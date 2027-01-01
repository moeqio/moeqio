# Streaming HTTPS / 流式上传、二进制下载

Linux x86-64, native Mojo 1.3.0 SDK, C compiler and thread-safe libcurl >=7.85 with TLS and asynchronous DNS. From the package root with MOJO_SDK_ROOT set:

```sh
cc -r backends/linux/https_sse.c backends/linux/http_stream.c -o stream.o
tools/mojo_env/mojo build -I . examples/http_stream/main.mojo -Xlinker stream.o -Xlinker -lcurl -o post
./post "$HTTPS_URL" "$CA_FILE" reply.bin
```

Use a controlled endpoint accepting the example's three bytes and fixture headers. Expected for a 200 four-byte reply with X-Test: sample: `ok 200 4 sample`. Use `-` for system trust. Legacy `moeqio.https_sse.relay_sse` stays separate.

Import `StreamRequest, stream_https` from `moeqio.http_stream`. Create `StreamRequest(url, method, ca)` (defaults GET, system trust). Methods GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS. Use `q.header(name,value)` for printable ASCII fields; host, framing, connection control and encoding negotiation are reserved. Add content type explicitly. Verified HTTPS HTTP/1.1, one blocking worker per call, no proxy, redirect or automatic retry. Failure after sending may leave an unknown remote outcome. Reconcile before resubmission.

Set `q.body` to binary bytes or supply a known size with an empty body and a top-level producer:

```mojo
def pull(ctx: Int, offset: Int, amount: Int) -> List[UInt8]:
    return List[UInt8](length=amount, fill=65)

# Inside the caller, before stream_https(q):
# q.upload_size = 67108864
# q.max_upload = q.upload_size
# q.pull = pull
```

Return 1..amount bytes (at most 16384) until exhausted. GET/HEAD have no payload. Independent max_upload and max_response default to 8 MiB; max_headers is 32768 bytes per direction (custom fields outbound, response header blocks inbound, configurable to 1 MiB). `stream_https(q)` collects owned bytes in `result.body`; set `q.collect=False` for bounded incremental consumption. No body buffering across callbacks in that mode or when relaying. Caller-owned data, callback allocations, TLS and libcurl buffers are additional. Only `kind == "ok"` indicates completion. Check `status`, `header(name)` or the alternating lower-case names and values in `headers`; `http_error` stops at non-2xx headers. `received` counts bytes presented, `uploaded` bytes supplied, neither guarantees delivery. `curl_code` is diagnostic. Partial bytes may survive failure. Require Content-Length or strict chunked framing for bodies; no trailers, extensions, close-delimited bodies, compressed content or non-ASCII headers.

Callbacks are synchronous non-raising thin functions. `q.context` is an opaque Int (default 0); keep referenced state alive through return. `q.observe(ctx, data: List[UInt8]) -> Bool` sees each borrowed decoded block before forwarding. False aborts. `q.complete(ctx) -> Bool` runs after verified HTTP completion and before any final chunk; false gives completion_error. `q.cancelled(ctx) -> Bool` returns true to stop. Keep callbacks short; they cannot be preempted. Monotonic budgets in ms: connect_ms 5000, first_byte_ms 10000 from start through first header line including upload time, idle_ms 15000 since last inbound header/body callback including downstream waits, total_ms 60000. Checks poll at up to 10 ms intervals outside callbacks and blocking system work.

`stream_https(q, fd)` borrows a connected Linux socket, emits a chunked binary response with no upstream header forwarding and waits for writable capacity before reading more. Close it on every return. Peer half-close counts as cancellation. If `committed`, never send another status or terminator. Use this mode for body-bearing responses only. `q.sse=True` requires 200 text/event-stream and selects that media type. It does not parse events: bind incremental event validation to observe and a final application decision to complete separately. The default completion hook accepts any HTTP-complete stream.
