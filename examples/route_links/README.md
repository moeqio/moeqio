# Reverse routing: generate links and read queries / 反向路由：生成链接并读取查询参数

After [setup / 环境准备](../../README.md) (Linux x86-64, Mojo 1.3.0), run [the in-memory example / 内存示例](main.mojo) from the extracted root / 请在解压根目录执行：

```sh
tools/mojo_env/mojo run -I . examples/route_links/main.mojo
```

Expected / 预期输出：

```text
/notes/a-7._~?page=3
PASS route links
```

## Generate / 生成路径

Use `from moeqio.route_links import RouteLinks`. Register `GET /notes/{id}` as integer 12 on one instance. `RouteLinks.path_for` takes that unique ID and a `Dict[String, String]` with exactly the capture names. `App` has no `path_for`. A separate router does not share these registrations.

在同一个 `RouteLinks` 实例上注册、生成和匹配。将 `GET /notes/{id}` 注册为唯一整数 12，调用 `path_for` 时字典键必须与占位符完全一致。`App` 没有此方法，另建路由表也不会同步注册。

```mojo
var links = RouteLinks()
links.register("GET", "/notes/{id}", 12)
var params = Dict[String, String]()
params["id"] = "a-7._~"
var target = String(links.path_for(12, params), "?page=", UInt64(3))
```

Use raw ASCII letters, digits and `-._~` only. Empty, `.` and `..` segments raise. Neither `a/b` nor `a%2Fb` works as a generated capture: incoming `/notes/a%2Fb` captures the literal `a%2Fb`. Choose a URL-safe ID instead of escaping the slash.

路径段只接受 ASCII 字母、数字和 `-._~`，空段、单点和双点会报错。生成时 `a/b` 和 `a%2Fb` 都会被拒绝；匹配时保留原文 `a%2Fb`。请改用安全标识符。

## Read back / 回读

The caller appends a decimal page. After `RequestDecoder.finish`, pass `request_path(req)` to `links.route` and the full request to [query_uint](../api/README.md). Check `RouteStatus.matched` before reading the ID and captures. Here page is 0–9; absence alone defaults to 1. `%32` reads as 2. Reject blank, out-of-range or duplicate decoded keys (`page=3&%70age=4`).

调用方追加十进制页码。解码 HTTP 请求后，用 `request_path(req)` 去掉查询串再匹配，确认命中后才读取路由编号和参数。将完整请求传给 `query_uint`。页码范围为 0–9，只有缺失时默认 1；`%32` 解码为 2，空值、越界和解码后重名都要拒绝。

## After registration changes / 注册变化后

`id=new` initially generates `/notes/new`. Registering literal `GET /notes/new` as 11 makes that saved path match 11. Generating it again for 12 raises `link resolves to another route`. Finish registration before publishing links. Discard stale paths and regenerate; if shadowed, change the ID or pattern rather than retrying unchanged.

新增固定路由 11 后，旧路径 `/notes/new` 仍可访问，但命中的是 11。此时为 12 再生成同一路径会报错。先完成注册再发布链接；注册变化后丢弃缓存并重新生成。若路径被遮蔽，请改用其他标识符或路径模式，原样重试无效。
