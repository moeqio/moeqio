**English** · [简体中文](README.zh-CN.md)

<img src="docs/assets/Moeqio-B10.svg" width="80" height="80" alt="Moeqio">

# Moeqio Community

[![v0.1.0-rc.7](https://img.shields.io/badge/release-v0.1.0--rc.7-006B60)](https://github.com/moeqio/moeqio/releases/tag/v0.1.0-rc.7)
[![Apache 2.0](https://img.shields.io/badge/license-Apache_2.0-235C96)](LICENSE)

**A Mojo runtime and service toolkit for building HTTP APIs, streaming responses and running local tasks.**

Moeqio (moh-eh-kee-oh, Q pronounced /k/) is independent of Modular and is not affiliated with or endorsed by Modular.

## Why Moeqio?

Test your routes before opening a socket. The same in-memory example checks the JSON body, the methods a client can use and what happens when a path is missing. When you need a real connection, use the loopback demo or a streaming server example.

<a name="quick-start--快速开始"></a>

## Quick start

From a checkout or extracted source tree, run the [health route](examples/service_quickstart/main.mojo) without a server or database.

- On Linux x86-64, install the native Mojo 1.3.0 SDK separately, plus Bash, coreutils and awk.
- Replace `/path/to/sdk` with the absolute prefix containing `bin/mojo`, `lib/mojo/std.mojoc` and `lib/libKGENCompilerRTShared.so`. Skip the export if a configured native `mojo` is on `PATH` or `MOJO` points to its absolute path.
- Only on LXC with verified dense CPU renumbering, export `MOJO_PRIVATE_MOUNT=1`. This requires util-linux and permission to create a private mount namespace.

Run from the source root:

```sh
export MOJO_SDK_ROOT=/path/to/sdk
tools/mojo_env/mojo --version
tools/mojo_env/mojo run -I . examples/service_quickstart/main.mojo
```

Expect `PASS: 200 JSON, 405 Allow, 404`. `GET /health` returns `{"ok":true}`. `POST /health` returns 405 with `Allow: GET, HEAD`. `GET /missing` returns 404.

## Features and examples

| Task | Where to start |
| --- | --- |
| Match dynamic routes, handle HEAD and Allow, detect conflicts | [Routing guide](examples/gallery/README.md) · [Caller](examples/gallery/main.mojo) |
| Generate links with `RouteLinks.path_for` | [Reverse routing](examples/route_links/README.md) · [Caller](examples/route_links/main.mojo) |
| Parse HTTP integers and return JSON (optional) | [API guide](examples/api/README.md) · [Caller](examples/api/main.mojo) · `from moeqio.api import query_uint, json_uint` |
| Stream HTTP responses and server-sent events (SSE) | [Streaming guide](examples/stream/README.md) · [Caller](examples/stream/main.mojo) · `from moeqio.stream import serve` |
| Send a streaming request or read incremental events | [HTTPS POST](examples/http_stream/README.md) · [Responses SSE and terminal states](examples/sse_reader/README.md) · `from moeqio.sse_https import stream_events` |
| Collect pages, replay records or render HTML | [SQLite collectors](examples/collectors/README.md) · [HTML examples](examples/ui/README.md) |

### Encode an event without a listener

The [standalone encoder](examples/event_stream/main.mojo) uses `from moeqio.event_stream import EventStream`. Run it from the source root:

```sh
tools/mojo_env/mojo run -I . examples/event_stream/main.mojo
```

`EventStream.encode` writes a named `news` event with multiline data to stdout. Look for `id: 9`, `retry: 250` and the `: heartbeat` comment. No listener starts.

### Try a local demo

The [runner](tools/local_demo/run.sh) needs Bash, coreutils, diff and grep. Native demos need a C compiler (`cc`); SQLite demos also need the SQLite development headers and library.

```sh
tools/local_demo/run.sh metrics
```

Expect one empty file and one four-byte file. For real sockets, choose **loopback** in the [task index](llms.txt).

## Documentation and AI integration

Give your coding assistant the bilingual [task index](llms.txt) and [RC7 release scope](RELEASE.md) from this checkout. Ask it to use the listed public imports, adapt the linked caller and run the command from the source root. Compare the result with the expected output. For example: “Use the health route example to test `GET /ready` in memory. Keep the 405 and 404 checks.”

RC7 is a release candidate. Underscore-prefixed helpers are internal; unlisted modules are experimental. Signatures may change before 1.0. There is no stable ABI or production SLA. In-memory tests do not verify network delivery, durability or sustained load.

### Tasks, storage and program boundaries

- [Task CLI](examples/task_cli.mojo) demonstrates rejection and cancellation. Use `from moeqio.channel import Channel, WaitStatus` and `from moeqio.runtime import task_scope`. Previous import paths still work.
- [Outbox report](examples/outbox_report/main.mojo) reads a SQLite snapshot through `moeqio.storage.outbox_report.outbox_html`.
- The `night_web` programs and the `local_outbox` crash injector are low-level integration fixtures. Standalone broker programs moved from `moeqio/` to [programs/](programs/) with companion imports under [programs/support](programs/support/). They are not public library modules.

### RC7: Mojo 1.3.0

Rebuild native adapters from this tree. Use the same SDK for compilation and linking. If the loader cannot locate the runtime, use `LD_LIBRARY_PATH="$MOJO_SDK_ROOT/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ./your-binary`. When migrating from Mojo 1.2, `find` and `rfind` now return an optional index. Use `.or_else(-1)` to preserve the previous missing-index convention and `StringSpan` for borrowed text.

Check documentation from the package root:

```sh
tools/mojo_env/mojo doc --diagnose-missing-doc-strings -Werror -o /dev/null moeqio
```

## License

[Apache License 2.0](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)
