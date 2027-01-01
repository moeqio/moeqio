from moeqio.route_links import RouteLinks
from moeqio.router import RouteStatus
from moeqio.http_wire import RequestDecoder
from moeqio.api import request_path, query_uint


def read_note(links: RouteLinks, target: String, expected: String) raises -> UInt64:
    # Decode HTTP, then match only the path. / 解码请求后，仅匹配路径。
    var decoder = RequestDecoder(4096, 4096)
    var raw = String("GET ", target, " HTTP/1.1\r\nHost: local\r\n\r\n")
    _ = decoder.feed(raw.as_bytes())
    var req = decoder^.finish()
    var hit = links.route(req.method, request_path(req))
    if hit.status != RouteStatus.matched or hit.route_id.value() != 12:
        raise Error("not a detail link")
    if hit.params["id"] != expected:
        raise Error("capture changed")
    var page = query_uint(req, "page", 0, 9, UInt64(1))
    if not page.value:
        raise Error("invalid page")
    return page.value.value()


def main() raises:
    var links = RouteLinks()
    links.register("GET", "/notes/{id}", 12)
    var params = Dict[String, String]()
    params["id"] = "new"
    var saved = links.path_for(12, params)
    # A later literal takes precedence. / 后加的固定路径优先。
    links.register("GET", "/notes/new", 11)
    if links.route("GET", saved).route_id.value() != 11:
        raise Error("expected literal")
    for bad in [String("new"), "a/b", "%2F", "雪", "", ".", ".."]:
        params["id"] = bad.copy()
        try:
            _ = links.path_for(12, params)
        except:
            continue
        raise Error("unexpected link")

    # Append a decimal query in caller code. / 调用方追加十进制查询参数。
    params["id"] = "a-7._~"
    var path = links.path_for(12, params)
    var target = String(path, "?page=", UInt64(3))
    if read_note(links, target, params["id"]) != 3 or read_note(links, path, params["id"]) != 1:
        raise Error("page mismatch")
    if read_note(links, "/notes/a%2Fb?page=%32", "a%2Fb") != 2:
        raise Error("encoding mismatch")
    for suffix in [String("?page=3&%70age=4"), "?page=", "?page=10"]:
        try:
            _ = read_note(links, path + suffix, params["id"])
        except e:
            if String(e) == "invalid page":
                continue
            raise Error(String(e))
        raise Error("invalid page accepted")
    print(target)
    print("PASS route links")
