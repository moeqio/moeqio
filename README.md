# Moeqio Community v0.1.0-rc.7 · Release candidate / 发布候选版

[Standalone SSE encoder / 独立 SSE 编码器示例](examples/event_stream/main.mojo) · `from moeqio.event_stream import EventStream`

Run from the source root / 在源码根目录运行：`tools/mojo_env/mojo run -I . examples/event_stream/main.mojo`

`EventStream.encode` writes a named `news` event with multiline data to stdout in this example. Look for `id: 9`, `retry: 250` and the `: heartbeat` comment. No listener is started. / 本例将含多行数据的 `news` 事件输出到终端，可看到 `id: 9`、`retry: 250` 和心跳注释 `: heartbeat`，不监听端口。

[Stream HTTP responses and SSE / HTTP 流式响应与服务器发送事件](examples/stream/README.md) · `from moeqio.stream import serve` · [caller / 示例](examples/stream/main.mojo)

Optional / 可选：[Bind HTTP integers and return JSON / 读取 HTTP 整数并返回 JSON](examples/api/README.md) · `from moeqio.api import query_uint, json_uint` · [caller / 示例](examples/api/main.mojo)

Moeqio (moh-eh-kee-oh, Q pronounced /k/) is an independent runtime and service toolkit for Mojo. It is not affiliated with or endorsed by Modular.

Moeqio 是面向 Mojo 的独立运行时与服务工具包。先在内存中测试 HTTP 路由，再按任务选择示例。

[Task index / 任务索引](llms.txt) · [HTML examples / HTML 示例](examples/ui/README.md) · [RC7 scope / 预览范围](RELEASE.md)

## Quick start / 快速开始

On Linux x86-64 install a native Mojo 1.3.0 SDK separately. Set `MOJO_SDK_ROOT` to its absolute prefix containing `bin/mojo`, `lib/mojo/std.mojoc` and `lib/libKGENCompilerRTShared.so`, or use an already configured native `mojo` on PATH (`MOJO` may specify its absolute path). Install Bash, coreutils and awk. Only on LXC with verified dense CPU renumbering, export `MOJO_PRIVATE_MOUNT=1` (requires util-linux and permission to create a private mount namespace). Run the [health route](examples/service_quickstart/main.mojo) from the extracted root.

Linux x86-64 需另装原生 Mojo 1.3.0 SDK、Bash、coreutils 和 awk。将 `MOJO_SDK_ROOT` 设为含 `bin/mojo` 和 `lib/mojo` 的绝对路径，或使用已配置好的原生 `mojo`。在解压根目录测试健康检查路由，无需服务器或数据库。

```sh
export MOJO_SDK_ROOT=/path/to/sdk  # replace with your SDK prefix / 改为实际路径
tools/mojo_env/mojo --version
tools/mojo_env/mojo run -I . examples/service_quickstart/main.mojo
```

Expect `PASS: 200 JSON, 405 Allow, 404`. `GET /health` returns `{"ok":true}`. `POST /health` returns 405 with `Allow: GET, HEAD`. `GET /missing` returns 404.

看到上述 PASS 表示三个断言场景均通过：GET 返回 JSON，POST 被拒绝并列出允许的方法，未知路径返回 404。此示例不监听端口。

[Dynamic routes, HEAD, Allow and conflicts / 动态路由、方法与冲突](examples/gallery/README.md) · [caller / 示例](examples/gallery/main.mojo)

[Reverse routing / 反向路由与生成链接](examples/route_links/README.md) · `RouteLinks.path_for` · [caller / 示例](examples/route_links/main.mojo)

## Try a local demo / 运行本地示例

For the [runner](tools/local_demo/run.sh), install Bash, coreutils, diff and grep. Native demos need a C compiler (`cc`); SQLite demos also need the SQLite development headers and library.

运行脚本需安装 Bash、coreutils、diff 和 grep。涉及原生代码的示例需有 C 编译器（`cc`），SQLite 示例还需 SQLite 开发头文件和库。

```sh
tools/local_demo/run.sh metrics
```

Expect one empty file and one four-byte file. For real sockets, choose **loopback** in the [task index](llms.txt).

预期统计结果为一个空文件和一个四字节文件。需要真实套接字时，请在任务索引中选择 **loopback**。

## RC7: Mojo 1.3.0

Rebuild with the same SDK used for linking. If the loader cannot locate the runtime, use `LD_LIBRARY_PATH="$MOJO_SDK_ROOT/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ./your-binary`. For callers migrating from Mojo 1.2, `find` and `rfind` now return an optional index; `.or_else(-1)` preserves the former missing-index convention. Use `StringSpan` for borrowed text.

请使用同一套 SDK 重新编译和链接。运行时库位于 `$MOJO_SDK_ROOT/lib`。`find` 和 `rfind` 现返回可选索引，使用 `.or_else(-1)` 可保留未找到时的旧行为。

Use `from moeqio.channel import Channel, WaitStatus` and `from moeqio.runtime import task_scope` for the task example. Previous import paths are retained. `examples/task_cli.mojo` demonstrates rejection and cancellation. `examples/outbox_report/main.mojo` reads a SQLite snapshot through `moeqio.storage.outbox_report.outbox_html`. The night_web programs and the local_outbox crash injector are low-level integration fixtures. Standalone broker programs have moved from `moeqio/` to `programs/` with companion imports under `programs/support`; they are not public library modules. Run `tools/mojo_env/mojo doc --diagnose-missing-doc-strings -Werror -o /dev/null moeqio` from the package root.
[HTTPS POST / 流式请求](examples/http_stream/README.md) · [Responses SSE / 增量事件终态](examples/sse_reader/README.md) `from moeqio.sse_https import stream_events` · [SQLite collectors / 分页采集与重放](examples/collectors/README.md)
