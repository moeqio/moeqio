"""Linux same-directory publication; atomic visibility, not crash durability."""
from std.ffi import c_int, external_call


def replace_bytes(path: String, body: List[UInt8]) raises:
    """Replace bytes for atomic output.

    Args:
        path: Path to use.
        body: Body (List[UInt8]).

    Raises:
        Reported failures include: NUL in output path; cannot create staging file; staging write failed; staging close failed; output rename failed.
    """
    # mkstemp needs a writable, NUL-terminated template. Keep its mutated
    # buffer alive through close, rename and any error cleanup.
    var name = List[UInt8]()
    var dest = List[UInt8]()
    var parent_end = 0
    for byte in path.as_bytes():
        if byte == 0:
            raise Error("NUL in output path")
        dest.append(byte)
        if byte == 47:
            parent_end = len(dest)
    dest.append(0)
    name.extend(Span(dest)[:parent_end])
    name.extend(String(".fetch-XXXXXX").as_bytes())
    name.append(0)
    var fd = external_call["mkstemp", c_int](name.unsafe_ptr())
    if fd < 0:
        raise Error("cannot create staging file")
    try:
        try:
            var pos = 0
            while pos < len(body):
                var n = external_call["write", Int](
                    fd, body.unsafe_ptr().unsafe_offset(pos), len(body) - pos
                )
                if n <= 0:
                    raise Error("staging write failed")
                pos += n
        finally:
            if external_call["close", c_int](fd) != 0:
                raise Error("staging close failed")
        if (
            external_call["rename", c_int](name.unsafe_ptr(), dest.unsafe_ptr())
            != 0
        ):
            raise Error("output rename failed")
    except e:
        if external_call["unlink", c_int](name.unsafe_ptr()) != 0:
            raise Error("cannot remove staging file")
        raise e^
