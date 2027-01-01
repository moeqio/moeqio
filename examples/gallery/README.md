# Gallery: route a print request / 画廊：匹配作品请求

Follow [setup](../../README.md) for Linux x86-64 and native Mojo 1.3.0. From the extracted root run the [example](main.mojo). It decodes complete HTTP requests in memory and prints routing decisions, without opening a socket or sending response bodies.

按[环境准备](../../README.md)配置 Linux x86-64 和原生 Mojo 1.3.0，在解压根目录运行[示例](main.mojo)。示例在内存中解码完整 HTTP 请求并打印路由结果，不监听端口，也不发送响应体。

```sh
tools/mojo_env/mojo run -I . examples/gallery/main.mojo
```

Look for these lines and the final `PASS gallery` / 检查以下输出和末尾的 `PASS gallery`：

```text
HEAD /gallery/iris/prints/ink-8 -> 73 iris ink-8 240
PUT /gallery/iris/prints/ink-8 -> 405 Allow: GET, HEAD
GET /gallery/iris/prints/cover -> 73 iris cover 240
HEAD /gallery/iris/prints/cover -> 74 metadata
POST /gallery/iris/prints/cover -> 75 upload
PUT /gallery/iris/prints/cover -> 405 Allow: GET, HEAD, POST
```

**Register once / 注册一次** — In `main`, each `{name}` captures one segment. Use the same `RouteLinks` to generate and match a path. `path_for` accepts a stricter alphabet than incoming captures: try `a/b` as `fields["code"]` and generation raises. See [link constraints](../route_links/README.md).

在 `main` 中，每个 `{name}` 捕获一个路径段。用同一个 `RouteLinks` 生成和匹配路径。生成路径比入站匹配更严格：将 `fields["code"]` 改成 `a/b`，生成时会报错。详见[生成限制](../route_links/README.md)。

**Match the method / 匹配请求方法** — In `inspect_request`, pass `req.method` unchanged. HEAD falls back to GET for `ink-8` but selects an explicit route for `cover`. On `method_not_allowed` join `hit.allow`; a missing path returns `not_found`. After a match read the ID before accessing pattern-specific fields.

`inspect_request` 原样传入 `req.method`。HEAD 访问 `ink-8` 时回退到 GET，访问 `cover` 时命中专用路由。方法被拒绝时拼接 `hit.allow`；路径不存在时返回 `not_found`。命中后先取编号，再读取相应模式的字段。

**Strings and queries / 字符串与查询** — Build text with `String(...)` and separate the path with `request_path(req)` instead of slicing by position. `a%2Fb` stays raw. Pass the full request to `query_uint`: `%37` becomes 7, missing width defaults to 240, and repeated values or widths outside 1–800 produce a 400 decision here.

用 `String(...)` 拼接文本，用 `request_path(req)` 提取路径，无需按位置切片。捕获值 `a%2Fb` 保持原样。把完整请求传给 `query_uint`：`%37` 解码为 7，缺省宽度为 240；本例将重复值或超出 1–800 的宽度判为 400。

**Check conflicts / 检查冲突** — `check_conflict` uses a separate `Router`. `register_checked` inserts on `None`; a conflict leaves the table intact. Each pattern fixes a different segment, so neither contains the other. Check `crossing`, both IDs and the surviving routes. Malformed declarations still raise.

`check_conflict` 使用独立的 `Router`。`register_checked` 返回 `None` 表示注册成功；发生冲突时原表不变。两个模式分别限定不同路径段，彼此不包含。检查 `crossing`、双方编号和拒绝后的匹配结果。非法声明仍会抛出异常。
