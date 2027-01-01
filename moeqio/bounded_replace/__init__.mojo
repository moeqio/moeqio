"""Replace one existing top-level member; not Merge Patch or an operation list."""
from ..bounded_merge_patch import MAX_BYTES, _Node, _document
from ..codec._json_pointer import _tokens
from ..codec.json_check import _Parser, check_json


comptime MAX_DEPTH = 16
"""Max depth for bounded replace."""


def replace_member(
    target: StringSpan, path: StringSpan, value: StringSpan
) raises -> String:
    """Return owned JSON text. All byte limits include surrounding whitespace.

    Args:
        target: Target (StringSpan).
        path: Path to use.
        value: Value (StringSpan).

    Returns:
        The String result of `replace_member`.

    Raises:
        Reported failures include: pointer byte limit exceeded; expected one JSON Pointer token; expected object target; result byte limit exceeded.
    """
    if len(path.as_bytes()) > MAX_BYTES:
        raise Error("pointer byte limit exceeded")
    check_json(target.as_bytes(), MAX_BYTES, MAX_DEPTH)
    # The inserted value has one containing object in the result.
    check_json(value.as_bytes(), MAX_BYTES, MAX_DEPTH - 1)
    var tokens = _tokens(path)
    if len(tokens) != 1:
        raise Error("expected one JSON Pointer token")
    var original = _Parser(target.as_bytes(), 0)
    original.space()
    var start = original.pos
    if original.peek() != 123:
        raise Error("expected object target")
    var member = original.locate(tokens, 0, MAX_DEPTH)
    var end = original.pos
    # Check decoded names in every object, including discarded subtrees.
    var nodes = List[_Node]()
    _ = _document(target, nodes)
    _ = _document(value, nodes)

    var replacement = _Parser(value.as_bytes(), 0)
    replacement.space()
    var first = replacement.pos
    replacement.value(MAX_DEPTH - 1)
    var length = member[0] - start + replacement.pos - first + end - member[1]
    if length > MAX_BYTES:
        raise Error("result byte limit exceeded")
    var result = String(
        StringSpan(unsafe_from_utf8=original.data[start : member[0]])
    )
    result += StringSpan(
        unsafe_from_utf8=replacement.data[first : replacement.pos]
    )
    result += StringSpan(unsafe_from_utf8=original.data[member[1] : end])
    return result^