from moeqio.api import query_uint, request_path
from moeqio.http_wire import RequestDecoder
from moeqio.route_links import RouteLinks
from moeqio.router import Router, RouteStatus


def inspect_request(links: RouteLinks, raw: String) raises -> String:
    var decoder = RequestDecoder(4096, 4096)
    _ = decoder.feed(raw.as_bytes())
    var req = decoder^.finish()
    # Keep HEAD intact. / 保留原始方法，由路由器处理 HEAD。
    var hit = links.route(req.method, request_path(req))
    if hit.status == RouteStatus.method_not_allowed:
        return String("405 Allow: ", String(", ").join(hit.allow))
    if hit.status == RouteStatus.not_found:
        return "404"
    if hit.status != RouteStatus.matched:
        raise Error("unexpected route status")
    var selected = hit.route_id.value()
    if selected == 74:
        return String(selected, " metadata")
    if selected == 75:
        return String(selected, " upload")
    if selected != 73:
        raise Error("unknown route")
    # Bind from the whole request. / 从完整请求中读取查询参数。
    var size = query_uint(req, "width", 1, 800, UInt64(240))
    if not size.value:
        return "400 invalid width"
    return String(selected, " ", hit.params["artist"], " ", hit.params["code"], " ", size.value.value())


def check_conflict() raises:
    # Independent table for structured diagnostics. / 独立的冲突诊断表。
    var routes = Router()
    routes.register("GET", "/gallery/{artist}/prints/{code}", 73)
    var conflict = routes.register_checked("GET", "/gallery/iris/{section}/{code}", 76)
    if not conflict:
        raise Error("expected overlap")
    var detail = conflict.take()
    if detail.kind != "crossing" or detail.existing_id != 73 or detail.proposed_id != 76:
        raise Error("wrong conflict")
    var kept = routes.route("GET", "/gallery/iris/prints/ink-8")
    if kept.status != RouteStatus.matched or kept.route_id.value() != 73:
        raise Error("lost print route")
    if routes.route("GET", "/gallery/iris/books/ink-8").status != RouteStatus.not_found:
        raise Error("rejected route leaked")


def check(links: RouteLinks, line: String, expected: String) raises:
    var raw = String(line, " HTTP/1.1\r\nHost: local\r\n\r\n")
    var result = inspect_request(links, raw)
    if result != expected:
        raise Error(String(line, " returned ", result))
    print(line, "->", result)


def main() raises:
    check_conflict()
    var links = RouteLinks()
    links.register("GET", "/gallery/{artist}/prints/{code}", 73)
    links.register("HEAD", "/gallery/iris/prints/cover", 74)
    links.register("POST", "/gallery/iris/prints/cover", 75)
    var fields = Dict[String, String]()
    fields["artist"] = "iris"
    fields["code"] = "ink-8"
    var path = links.path_for(73, fields)
    check(links, String("GET ", path, "?width=", UInt64(320)), "73 iris ink-8 320")
    check(links, String("HEAD ", path), "73 iris ink-8 240")
    check(links, String("PUT ", path), "405 Allow: GET, HEAD")
    check(links, "GET /gallery/iris/prints/cover", "73 iris cover 240")
    check(links, "HEAD /gallery/iris/prints/cover", "74 metadata")
    check(links, "POST /gallery/iris/prints/cover", "75 upload")
    check(links, "PUT /gallery/iris/prints/cover", "405 Allow: GET, HEAD, POST")
    check(links, "PUT /gallery", "404")
    check(links, "GET /gallery/lee/prints/a%2Fb?width=%37", "73 lee a%2Fb 7")
    check(links, String("GET ", path, "?width=801"), "400 invalid width")
    check(links, String("GET ", path, "?width=1&width=2"), "400 invalid width")
    print("PASS gallery")