"""Read-only RFC 6902 test with exact decimal equality."""

from std.collections import Set
from moeqio.codec._json_pointer import _tokens
from moeqio.codec.json_check import _Parser, check_json, json_pointer


def _string(mut p: _Parser[_]) raises -> String:
    # Opening quote consumed; the bounded recognizer already checked UTF-8.
    var bytes = List[UInt8]()
    while not p.eat(34):
        if p.eat(92):
            var decoded = chr(p.escape())
            for b in decoded.as_bytes():
                bytes.append(b)
        else:
            bytes.append(p.data[p.pos])
            p.pos += 1
    return String(StringSpan(unsafe_from_utf8=Span(bytes)))


def _exponent(digits: Span[UInt8, _], negative: Bool, shift: Int) -> String:
    # Add the bounded decimal-point shift without bounding the input exponent.
    var start = 0
    while start < len(digits) and digits[start] == 48:
        start += 1
    if len(digits) - start < 18:
        var n = 0
        for i in range(start, len(digits)):
            n = n * 10 + Int(digits[i]) - 48
        return String((-n if negative else n) + shift)
    # For a long magnitude, shift cannot change the sign (it is at most
    # the coefficient length). Propagate the signed carry right to left.
    var carry = -shift if negative else shift
    var rev = List[UInt8]()
    for i in reversed(range(start, len(digits))):
        var n = Int(digits[i]) - 48 + carry
        var digit = ((n % 10) + 10) % 10
        rev.append(UInt8(digit + 48))
        carry = (n - digit) // 10
    if carry > 0:
        rev.append(UInt8(48 + carry))
    while len(rev) > 1 and rev[len(rev) - 1] == 48:
        _ = rev.pop()
    if negative:
        rev.append(45)
    rev.reverse()
    return String(StringSpan(unsafe_from_utf8=Span(rev)))


def _number(mut p: _Parser[_]) -> String:
    var negative = p.eat(45)
    var digits = List[UInt8]()
    var fraction = False
    var shift = 0
    while 48 <= p.peek() <= 57 or p.peek() == 46:
        if p.eat(46):
            fraction = True
        else:
            digits.append(p.data[p.pos])
            p.pos += 1
            if fraction:
                shift -= 1
    var neg_exp = False
    if p.eat(101) or p.eat(69):
        neg_exp = p.eat(45)
        _ = p.eat(43)
    var start = p.pos
    while 48 <= p.peek() <= 57:
        p.pos += 1
    var first = 0
    while first < len(digits) and digits[first] == 48:
        first += 1
    if first == len(digits):
        return "0;"
    var end = len(digits)
    while digits[end - 1] == 48:
        end -= 1
        shift += 1
    var result = String("-" if negative else "")
    result += StringSpan(unsafe_from_utf8=Span(digits)[first:end])
    result += "e" + _exponent(p.data[start : p.pos], neg_exp, shift) + ";"
    return result^


def _framed(text: String) -> String:
    return String(len(text.as_bytes())) + ":" + text


def _canonical(mut p: _Parser[_]) raises -> String:
    # Prefix-free encoding: frame decoded strings, delimit numbers and
    # containers. Sort object names only; array order remains significant.
    p.space()
    if p.eat(34):
        return "s" + _framed(_string(p))
    if p.eat(123):
        var members = Dict[String, String]()
        var keys = List[String]()
        p.space()
        while not p.eat(125):
            p.pos += 1
            var key = _string(p)
            if key in members:
                raise Error("duplicate JSON member")
            keys.append(key.copy())
            p.space()
            p.pos += 1
            members[key^] = _canonical(p)
            p.space()
            _ = p.eat(44)
            p.space()
        sort(keys)
        var result = String("{")
        for key in keys:
            result += _framed(key)
            result += members[key]
        return result + "}"
    if p.eat(91):
        var result = String("[")
        p.space()
        while not p.eat(93):
            result += _canonical(p)
            p.space()
            _ = p.eat(44)
            p.space()
        return result + "]"
    var c = p.peek()
    if c == 116 or c == 102 or c == 110:
        var start = p.pos
        p.pos += 5 if c == 102 else 4
        return String(StringSpan(unsafe_from_utf8=p.data[start : p.pos]))
    return _number(p)


def assert_json_value(
    data: Span[UInt8, _],
    max_bytes: Int,
    max_depth: Int,
    path: StringSpan,
    expected: Span[UInt8, _],
) raises:
    """Assert json value for json patch test.

    Args:
        data: Data (Span[UInt8, _]).
        max_bytes: Max bytes (Int).
        max_depth: Max depth (Int).
        path: Path to use.
        expected: Expected (Span[UInt8, _]).

    Raises:
        Reported failures include: JSON test value mismatch.
    """
    var bounds = json_pointer(data, max_bytes, max_depth, path)
    check_json(expected, max_bytes, max_depth)
    if path:
        # Reject duplicates even outside the selected subtree.
        var whole = _Parser(data, 0)
        _ = _canonical(whole)
    var actual = _Parser(data, bounds[0])
    var want = _Parser(expected, 0)
    if _canonical(actual) != _canonical(want):
        raise Error("JSON test value mismatch")


comptime MAX_PATCH_TESTS = 64
"""Max patch tests for json patch test."""


def _operation(mut p: _Parser[_], data: Span[UInt8, _], depth: Int) raises:
    if not p.eat(123):
        p.fail("expected JSON Patch operation object")
    var names = Set[String]()
    var op = String()
    var path = String()
    var expected = String()
    p.space()
    while not p.eat(125):
        p.pos += 1  # opening quote; check_json validated the complete patch
        var key = _string(p)
        if key in names:
            p.fail("duplicate JSON Patch member")
        names.add(key.copy())
        p.space()
        p.pos += 1  # colon
        p.space()
        if key == "op" or key == "path":
            if not p.eat(34):
                p.fail("expected string op or path")
            if key == "op":
                op = _string(p)
            else:
                path = _string(p)
        elif key == "value":
            expected = _canonical(p)
        else:
            _ = _canonical(p)  # ignore extension, but reject nested duplicates
        p.space()
        _ = p.eat(44)
        p.space()
    if "op" not in names or "path" not in names:
        p.fail("missing JSON Patch op or path")
    if op != "test":
        p.fail("unsupported JSON Patch operation")
    if "value" not in names:
        p.fail("missing JSON Patch test value")
    var tokens = _tokens(path)
    var actual = _Parser(data, 0)
    try:
        var bounds = actual.locate(tokens, 0, depth)
        actual.pos = bounds[0]
    except e:
        raise Error("JSON Patch assertion failed: " + String(e))
    if _canonical(actual) != expected:
        raise Error("JSON Patch assertion failed: value mismatch")


def assert_json_patch(
    data: Span[UInt8, _], max_bytes: Int, max_depth: Int, patch: Span[UInt8, _]
) raises:
    """Require all tests in a bounded raw patch array to pass, without edits.

    Args:
        data: Data (Span[UInt8, _]).
        max_bytes: Max bytes (Int).
        max_depth: Max depth (Int).
        patch: Patch (Span[UInt8, _]).

    Raises:
        Propagates errors from the underlying json patch test operations.
    """
    check_json(data, max_bytes, max_depth)
    check_json(patch, max_bytes, max_depth)
    var p = _Parser(patch, 0)
    p.space()
    if not p.eat(91):
        p.fail("expected JSON Patch array")
    var whole = _Parser(data, 0)
    _ = _canonical(whole)  # reject ambiguous names, including with zero tests
    var count = 0
    p.space()
    while not p.eat(93):
        if count == MAX_PATCH_TESTS:
            p.fail("JSON Patch operation limit exceeded")
        _operation(p, data, max_depth)
        count += 1
        p.space()
        _ = p.eat(44)
        p.space()