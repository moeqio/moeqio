# Moeqio Community v0.1.0-rc.7 · Release scope / 发布范围

Optional / 可选：[Bind HTTP integers and return JSON / 读取 HTTP 整数并返回 JSON](examples/api/README.md) · `from moeqio.api import query_uint, json_uint` · [caller / 示例](examples/api/main.mojo)

This candidate includes `moeqio.api` for bounded HTTP field parsing and JSON replies. Existing handlers need no migration. These in-memory examples do not establish network delivery, durability or sustained-load performance.

本候选版提供可选的 HTTP 字段解析与 JSON 响应辅助接口。原有处理函数无需迁移。内存示例不验证网络送达、持久性或持续负载表现。

Render [HTML fragments / HTML 片段渲染](examples/ui/README.md) via `moeqio.ui`. The caller handles validation and persistence. / 校验与保存由调用方负责。

Start with the [quick start](README.md). The [task index](llms.txt) defines the preview scope: in-memory HTTP routing, file metrics, JSON validation, channels and task cleanup, two loopback clients, SQLite import and local outbox recovery.

请从[快速开始](README.md)入手。[任务索引](llms.txt)限定了预览范围：内存 HTTP 路由、文件指标、JSON 校验、通道与任务清理、双客户端回环通信、SQLite 导入和本地发件箱中断恢复。

This snapshot provides sources and examples. Install Mojo 1.3.0 separately and rebuild native adapters from this tree using the [runner](tools/local_demo/run.sh). Use the public imports in the index. Underscore-prefixed helpers are internal; unlisted modules are experimental. Pre-1.0 signatures may change. This preview offers no stable ABI or production SLA.

本预览提供源码和示例。请另装 Mojo 1.3.0，按运行脚本用同一份源码重建原生适配器。请使用索引中的公开导入路径。下划线开头的辅助接口仅供内部使用，未列出的模块属于实验功能。1.0 前接口签名可能变化，预览版不承诺稳定 ABI 或生产服务等级。

## Network recovery / 网络恢复

`serve_loopback` now backs off cooperatively on resource exhaustion, with at most eight retries per consecutive failure sequence. Rebuild the matching C adapter. Raw `net_accept` still returns -1 for EMFILE. The separate release harness covers raw accept errors, same-listener recovery and sustained exhaustion.

文件描述符暂时耗尽时，服务在原监听器上限次退避重试。持续耗尽则返回错误；底层接口保留原错误码。请配套重编译 C 适配器。