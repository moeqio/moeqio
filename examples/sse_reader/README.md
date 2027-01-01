# Strict Responses over HTTPS / 严格验证事件流

Linux, Mojo 1.3.0, cc, libcurl ≥7.85 with TLS. From package root, set MOJO_SDK_ROOT and use a local fixture that accepts POST {"stream":true} and emits a completed event. / 在源码根目录设置 SDK，使用本地 HTTPS 服务和证书。

```sh
cc -r backends/linux/https_sse.c backends/linux/http_stream.c -o stream.o
tools/mojo_env/mojo build -I . examples/sse_reader/responses.mojo -Xlinker stream.o -Xlinker -lcurl -o responses
./responses https://127.0.0.1:8443/v1/responses cert.pem
```

Expected `ok 1 False` without relay. `from moeqio.sse_https import stream_events`; see [caller](responses.mojo). `stream_events[classify](q^, state, fd)` consumes a StreamRequest, disables collection, replaces observe/complete and preserves pull/cancel context. It requires HTTP 200 SSE and strict event EOF with a terminal. First terminal fixes the decision; later bytes can still be relayed. Observer rejection suppresses the current block. Completion failure may follow partial forwarded bytes. Require HTTP kind ok AND Outcome.SUCCESS. Close the optional inherited socket on return. After commitment never add a status, final chunk or replay; reconcile unknown operations before retry.

请求移交后同步调用，状态借用至返回。必须同时检查 HTTP 和应用终态。已提交后失败只关闭连接，不补结束块、不自动重试。可选第三参数为继承的下游套接字。

Pass decoded HTTP body bytes, one reader per stream. `feed[visit](chunk: Span[UInt8, _], state)` raises on invalid complete UTF-8 lines. `visit(mut state: T, event: SseEvent) -> Int` runs synchronously; copy to retain. Caller storage is outside reader limits. Return Outcome.PENDING to continue; any terminal result stops immediately, ignoring remaining input. `finish()` returns Outcome(code, partial). Default EOF succeeds and discards a tail. Both flags default false. Strict partial data/event or unfinished line → TRUNCATED before required marker check → MISSING_TERMINAL. Positive max_line_bytes=65536, max_event_bytes=1048576 count non-CR/LF bytes including BOM and comments until blank line; overflow → LIMIT.

每个流使用独立读取器；只传 HTTP 正文字节。回调同步执行，保留事件需复制，调用方自行限制存储。默认 EOF 丢弃残尾并成功；严格模式拒绝残尾，要求终止标记时缺失即失败。行和事件上限按字节计，不含换行。首次终止结果固定。

Responses checks one root JSON `type` (literal wire spellings response.completed → SUCCESS, response.failed → FAILED, response.incomplete → INCOMPLETE); malformed objects or duplicate type → INVALID. `[DONE]` is ignored unless allow_done=True. / 仅识别顶层 type 的上述原文字面值，不匹配正文子串；默认不接受 [DONE] 为成功标记。
