[English](README.md) · **简体中文**

<img src="docs/assets/Moeqio-B10.svg" width="80" height="80" alt="Moeqio">

# Moeqio Community

[![v0.1.0-rc.7](https://img.shields.io/badge/release-v0.1.0--rc.7-006B60)](https://github.com/moeqio/moeqio/releases/tag/v0.1.0-rc.7)
[![Apache 2.0](https://img.shields.io/badge/license-Apache_2.0-235C96)](LICENSE)

**Moeqio 是面向 Mojo 的运行时与服务工具包，可用于构建 HTTP API、流式发送响应和运行本地任务。**

Moeqio（读作 moh-eh-kee-oh，Q 发 /k/ 音）是独立项目，与 Modular 无隶属关系，也未获其背书。

## 为什么选择 Moeqio？

不必先启动服务器，就能测试路由。只需一个内存示例，即可检查 JSON 响应体、客户端能使用哪些 HTTP 方法，以及路径不存在时的响应。需要真实连接时，可以运行回环通信示例或流式服务器示例。

## 快速开始

在克隆或解压后的源码目录中运行[健康检查路由](examples/service_quickstart/main.mojo)，无需服务器或数据库。

- 在 Linux x86-64 上另行安装原生 Mojo 1.3.0 SDK，以及 Bash、coreutils 和 awk。
- 将 `/path/to/sdk` 替换为包含 `bin/mojo`、`lib/mojo/std.mojoc` 和 `lib/libKGENCompilerRTShared.so` 的 SDK 根目录绝对路径。如果 `PATH` 中已有配置好的原生 `mojo`，或 `MOJO` 已指向该程序的绝对路径，可跳过 `export` 命令。
- 仅当确认 LXC 将 CPU 编号重新映射为从零开始的连续编号时，才执行 `export MOJO_PRIVATE_MOUNT=1`。这需要 util-linux 和创建私有挂载命名空间的权限。

在源码根目录运行：

```sh
export MOJO_SDK_ROOT=/path/to/sdk
tools/mojo_env/mojo --version
tools/mojo_env/mojo run -I . examples/service_quickstart/main.mojo
```

预期输出为 `PASS: 200 JSON, 405 Allow, 404`。`GET /health` 返回 `{"ok":true}`；`POST /health` 返回 405，响应头包含 `Allow: GET, HEAD`；`GET /missing` 返回 404。

## 功能与示例

| 任务 | 从这里开始 |
| --- | --- |
| 匹配动态路由、处理 HEAD 和 Allow、检测冲突 | [路由指南](examples/gallery/README.md) · [调用示例](examples/gallery/main.mojo) |
| 用 `RouteLinks.path_for` 生成链接 | [反向路由](examples/route_links/README.md) · [调用示例](examples/route_links/main.mojo) |
| 解析 HTTP 整数字段并返回 JSON（可选） | [API 指南](examples/api/README.md) · [调用示例](examples/api/main.mojo) · `from moeqio.api import query_uint, json_uint` |
| 流式发送 HTTP 响应和服务器发送事件（SSE） | [流式响应指南](examples/stream/README.md) · [调用示例](examples/stream/main.mojo) · `from moeqio.stream import serve` |
| 发送流式请求或增量读取事件 | [HTTPS POST](examples/http_stream/README.md) · [Responses SSE 与终态判断](examples/sse_reader/README.md) · `from moeqio.sse_https import stream_events` |
| 分页采集、重放记录或渲染 HTML | [SQLite 采集器](examples/collectors/README.md) · [HTML 示例](examples/ui/README.md) |

### 在不监听端口的情况下编码事件

[独立编码器示例](examples/event_stream/main.mojo)使用 `from moeqio.event_stream import EventStream`。在源码根目录运行：

```sh
tools/mojo_env/mojo run -I . examples/event_stream/main.mojo
```

`EventStream.encode` 将名为 `news`、包含多行数据的事件写入标准输出。请查看 `id: 9`、`retry: 250` 和心跳注释 `: heartbeat`。此示例不监听端口。

### 运行本地示例

[运行脚本](tools/local_demo/run.sh)需要 Bash、coreutils、diff 和 grep。涉及原生代码的示例需要 C 编译器（`cc`）；SQLite 示例还需要 SQLite 开发头文件和库。

```sh
tools/local_demo/run.sh metrics
```

预期统计结果为一个空文件和一个四字节文件。需要真实套接字时，请在[任务索引](llms.txt)中选择 **loopback**。

## 文档与 AI 集成

将当前源码中的[双语任务索引](llms.txt)和 [RC7 发布范围](RELEASE.md)提供给 AI 编程助手。请它使用索引列出的公开导入路径，修改链接中的调用示例，在源码根目录运行对应命令，并对照预期输出检查结果。例如：“参考健康检查路由示例，在内存中测试 `GET /ready`，保留 405 和 404 检查。”

RC7 是发布候选版。以下划线开头的辅助接口仅供内部使用，未列出的模块属于实验功能。1.0 之前接口签名可能变化，不承诺稳定的 ABI 或生产环境服务等级（SLA）。内存测试不能验证网络送达、持久性或持续负载表现。

### 任务、存储与独立程序的使用范围

- [任务命令行示例](examples/task_cli.mojo)演示拒绝与取消。使用 `from moeqio.channel import Channel, WaitStatus` 和 `from moeqio.runtime import task_scope`。原有导入路径仍然可用。
- [发件箱报告](examples/outbox_report/main.mojo)通过 `moeqio.storage.outbox_report.outbox_html` 读取 SQLite 快照。
- `night_web` 系列程序和 `local_outbox` 崩溃注入器用于底层集成测试。独立的消息代理程序已从 `moeqio/` 移至 [programs/](programs/)，配套模块位于 [programs/support](programs/support/)。这些程序不是公开的库模块。

### RC7：Mojo 1.3.0

请从当前源码重新构建原生适配器，编译和链接时使用同一套 SDK。如果加载器找不到运行时库，请使用 `LD_LIBRARY_PATH="$MOJO_SDK_ROOT/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ./your-binary`。从 Mojo 1.2 迁移时，请注意 `find` 和 `rfind` 现在返回可选索引。使用 `.or_else(-1)` 可保留未找到时返回 `-1` 的约定；借用文本请用 `StringSpan`。

在包根目录检查文档：

```sh
tools/mojo_env/mojo doc --diagnose-missing-doc-strings -Werror -o /dev/null moeqio
```

## 许可证

[Apache 许可证 2.0](LICENSE) · [第三方声明](THIRD_PARTY_NOTICES.md)
