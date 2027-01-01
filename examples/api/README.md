# Bind HTTP integers and return JSON / 读取 HTTP 整数并返回 JSON

Optional in Community v0.1.0-rc.7. Follow [setup](../../README.md) for Linux x86-64 and Mojo 1.3.0. From the extracted root, use one import directory. No server or overlay is needed.

社区版 v0.1.0-rc.7 可选接口。按[安装说明](../../README.md)准备 Linux x86-64 和 Mojo 1.3.0。在解压根目录执行，只需一个导入目录，无需服务器或额外源码。

```sh
tools/mojo_env/mojo run -I . examples/api/main.mojo
tools/mojo_env/mojo run -I . examples/api/wire.mojo
```

[Read a query / 读取查询参数](main.mojo) → `PASS import path query json`<br>
[Validate a POST before updating / 更新前校验 POST](wire.mojo) → `PASS strict keys media limit wire HEAD Allow budget commit`

[Generate a path and bind its query / 生成路径并绑定查询参数](../route_links/README.md) · `RouteLinks.path_for`

Import only the helpers you need from [moeqio.api](../../moeqio/api/__init__.mojo). Existing imports still work. / 从 [moeqio.api](../../moeqio/api/__init__.mojo) 按需导入；原有导入方式仍可用。

```mojo
from moeqio.api import request_path, path_uint, query_uint, json_uint, json_reply
```

- `request_path` returns the raw path before the first `?`. `path_uint` reads a route capture as unpadded decimal. Bounds are inclusive. / 取首个 `?` 前的原始路径；路由参数须为无多余前导零的十进制数，范围含两端。
- `query_uint` requires one decoded key. Only absence permits an explicit default. In the first example `/a` yields zero and `/a?q=4?` fails. / 查询键解码后须唯一。只有缺失时才用指定默认值；示例中 `/a` 得到零，`/a?q=4?` 被拒绝。
- `json_uint` requires exactly `application/json` and one occurrence of the requested integer. The wire caller separately enforces its 16-byte body limit and rejects extra keys. / 媒体类型须严格为 `application/json`，目标整数字段只能出现一次。第二个示例另行限制请求体最多 16 字节并拒绝额外字段。
- A `Binding` owns the result. Check `if not n.value` before `n.value.value()`; zero is valid. On failure inspect `source`, `field`, `code` or return `n.reject(cap)` (415 for media, otherwise 400). / 结果归 `Binding` 所有。先检查可选值是否存在，零有效。失败时查看来源、字段和错误码，或返回拒绝响应（媒体类型错误为 415，其他为 400）。
- For App handlers, call `json_reply(status, body, cap)` with the App body budget before changing state. Invalid JSON or excess bytes raise. Constructing a response does not confirm delivery; verify state before retrying a write after a lost reply. / App 处理器应在修改状态前用相同的响应体字节上限构造 JSON 响应；格式错误或超限会抛错。构造成功不代表送达，响应丢失后先核实状态再重试写入。