"""Apply RFC 7396 to two independently bounded JSON texts."""
from ..codec.json_check import _Parser


comptime MAX_BYTES = 4096
"""Max bytes for bounded merge patch."""


@fieldwise_init
struct _Member(Copyable, Movable):
    var spelling: String
    var child: Int


@fieldwise_init
struct _Node(Movable):
    # Objects carry members; arrays and scalars keep their exact JSON text.
    var raw: String
    var members: Dict[String, _Member]


def _text(data: Span[UInt8, _]) -> String:
    return String(StringSpan(unsafe_from_utf8=data))


def _key(mut p: _Parser[_]) raises -> String:
    if not p.eat(34):
        p.fail("expected member name")
    var start = p.pos
    p.string_body()  # validate UTF-8 and escapes before decoding
    var end = p.pos - 1
    p.pos = start
    var decoded = List[UInt8]()
    while p.pos < end:
        if p.eat(92):
            var scalar = chr(p.escape())
            for b in scalar.as_bytes():
                decoded.append(b)
        else:
            decoded.append(p.data[p.pos])
            p.pos += 1
    p.pos += 1
    return _text(Span(decoded))


def _parse(mut p: _Parser[_], mut nodes: List[_Node]) raises -> Int:
    p.space()
    var start = p.pos
    var members = Dict[String, _Member]()
    var object = p.eat(123)
    if object or p.eat(91):
        var close = 125 if object else 93
        p.space()
        if not p.eat(close):
            while True:
                if object:
                    var key_start = p.pos
                    var name = _key(p)
                    var spelling = _text(p.data[key_start : p.pos])
                    if name in members:
                        p.fail("duplicate object member")
                    p.space()
                    if not p.eat(58):
                        p.fail("expected colon")
                    var child = _parse(p, nodes)
                    members[name^] = _Member(spelling^, child)
                else:
                    # Validate even objects buried in a replaced array, but
                    # don't retain their nodes once duplicate checks finish.
                    var discard = List[_Node]()
                    _ = _parse(p, discard)
                p.space()
                if p.eat(close):
                    break
                if not p.eat(44):
                    p.fail("expected comma or closing delimiter")
                p.space()
    else:
        p.value(0)
    var raw = String() if object else _text(p.data[start : p.pos])
    nodes.append(_Node(raw^, members^))
    return len(nodes) - 1


def _document(text: StringSpan, mut nodes: List[_Node]) raises -> Int:
    var p = _Parser(text.as_bytes(), 0)
    var root = _parse(p, nodes)
    p.space()
    if p.pos != len(p.data):
        p.fail("unexpected trailing data")
    return root


def _emit(
    nodes: List[_Node], target: Int, patch: Int, mut out_text: String
) raises:
    # -1 means absent, distinct from the JSON value null.
    var active = target if patch < 0 else patch
    if nodes[active].raw:
        out_text += nodes[active].raw
        return
    out_text += "{"
    var comma = False
    if target >= 0:
        for entry in nodes[target].members.items():
            if patch >= 0 and entry.key in nodes[patch].members:
                continue
            if comma:
                out_text += ","
            comma = True
            out_text += entry.value.spelling
            out_text += ":"
            _emit(nodes, entry.value.child, -1, out_text)
    if patch >= 0:
        for entry in nodes[patch].members.items():
            var child = entry.value.child
            if nodes[child].raw == "null":
                continue
            if comma:
                out_text += ","
            comma = True
            out_text += entry.value.spelling
            out_text += ":"
            var old = -1
            if target >= 0 and entry.key in nodes[target].members:
                old = nodes[target].members[entry.key].child
            _emit(nodes, old, child, out_text)
    out_text += "}"


def merge_patch(target: StringSpan, patch: StringSpan) raises -> String:
    """Return a complete new JSON text, or raise without emitting output.

    Args:
        target: Target (StringSpan).
        patch: Patch (StringSpan).

    Returns:
        The String result of `merge_patch`.

    Raises:
        Reported failures include: JSON byte limit exceeded.
    """
    if len(target.as_bytes()) > MAX_BYTES or len(patch.as_bytes()) > MAX_BYTES:
        raise Error("JSON byte limit exceeded")
    var nodes = List[_Node]()
    var original = _document(target, nodes)
    var changes = _document(patch, nodes)
    var result = String()
    _emit(nodes, original, changes, result)
    return result^