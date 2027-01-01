from std.sys import argv
from moeqio.json_patch_test import assert_json_patch, assert_json_value
from moeqio.codec.json_check import MAX_JSON_DEPTH, check_json, json_pointer


# CLI ceiling independent of available system memory.
comptime MAX_FILE_BYTES = 16 * 1024 * 1024


def limit(text: String, ceiling: Int) raises -> Int:
    if not text:
        raise Error("empty limit")
    var n = 0
    for c in text.as_bytes():
        if c < 48 or c > 57:
            raise Error("expected unsigned decimal limit")
        n = n * 10 + Int(c) - 48
        if n > ceiling:
            raise Error("limit exceeds supported maximum of " + String(ceiling))
    return n


# Keep CLI representation decoding here: the source bundle ships this file
# as a standalone client of the string-form pointer API.
def hex_digit(b: UInt8) raises -> Int:
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 65 and b <= 70:
        return Int(b) - 55
    if b >= 97 and b <= 102:
        return Int(b) - 87
    raise Error("invalid percent escape in pointer fragment")


def decode_fragment(fragment: StringSpan) raises -> String:
    var raw = fragment.as_bytes()
    if not raw or raw[0] != 35:
        raise Error("pointer fragment must start with #")
    var decoded = List[UInt8]()
    var i = 1
    while i < len(raw):
        var b = raw[i]
        i += 1
        if b == 37:  # %HH
            if len(raw) - i < 2:
                raise Error("incomplete percent escape in pointer fragment")
            b = UInt8(16 * hex_digit(raw[i]) + hex_digit(raw[i + 1]))
            i += 2
        elif not (
            (b >= 48 and b <= 57)
            or (b >= 65 and b <= 90)
            or (b >= 97 and b <= 122)
            or b in StringSpan("-._~!$&'()*+,;=:@/?").as_bytes()
        ):
            raise Error("invalid literal byte in URI fragment")
        decoded.append(b)
    return String(from_utf8=decoded)


def main() raises:
    var args = argv()
    var testing = len(args) == 7 and args[4] == "--test"
    var patch = len(args) == 6 and args[4] == "--test-patch"
    var fragment = len(args) == 6 and args[4] == "--pointer-fragment"
    var pointer = len(args) == 6 and args[4] == "--pointer"
    if (
        not testing
        and not patch
        and not fragment
        and not pointer
        and len(args) != 4
    ):
        raise Error(
            "usage: json_check FILE MAX_BYTES MAX_DEPTH [--pointer PATH |"
            " --pointer-fragment FRAGMENT | --test PATH EXPECTED_JSON |"
            " --test-patch PATCH_JSON]"
        )
    var size = limit(String(args[2]), MAX_FILE_BYTES)
    var depth = limit(String(args[3]), MAX_JSON_DEPTH)
    var data = List[UInt8]()
    with open(String(args[1]), "r") as file:
        while True:
            var chunk = file.read_bytes(min(65536, size - len(data) + 1))
            if not chunk:
                break
            if len(chunk) > size - len(data):
                raise Error("JSON byte limit exceeded")
            data.extend(chunk^)
    if patch:
        assert_json_patch(Span(data), size, depth, args[5].as_bytes())
        print("OK")
        return
    if testing:
        assert_json_value(Span(data), size, depth, args[5], args[6].as_bytes())
        print("OK")
        return
    if pointer or fragment:
        var path = decode_fragment(args[5]) if fragment else String(args[5])
        var bounds = json_pointer(Span(data), size, depth, path)
        print(StringSpan(unsafe_from_utf8=Span(data)[bounds[0] : bounds[1]]))
        return
    check_json(Span(data), size, depth)
    print("OK")