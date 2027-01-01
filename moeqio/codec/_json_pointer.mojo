"""RFC 6901 string-form reference tokens (not URI fragments)."""


def _tokens(path: StringSpan) raises -> List[String]:
    var result = List[String]()
    if not path:
        return result^
    if not path.startswith("/"):
        raise Error("JSON Pointer must start with /")
    var data = path.as_bytes()
    var i = 1
    while True:
        var token = List[UInt8]()
        while i < len(data) and data[i] != 47:
            var c = data[i]
            i += 1
            if c == 126:
                if i == len(data) or (data[i] != 48 and data[i] != 49):
                    raise Error("invalid JSON Pointer escape")
                c = 126 if data[i] == 48 else 47
                i += 1
            token.append(c)
        result.append(String(StringSpan(unsafe_from_utf8=Span(token))))
        if i == len(data):
            return result^
        i += 1