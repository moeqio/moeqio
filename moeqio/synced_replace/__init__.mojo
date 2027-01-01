"""Linux same-directory publication with file and directory sync."""
from std.ffi import c_int, external_call


def synced_replace(path: String, body: List[UInt8]) raises:
    """Synced replace for synced replace.

    Args:
        path: Path to use.
        body: Body (List[UInt8]).

    Raises:
        Reported failures include: NUL in output path; cannot open output directory; published-but-sync-unconfirmed.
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
    var parent = List[UInt8]()
    if parent_end:
        parent.extend(Span(dest)[:parent_end])
    else:
        parent.append(46)  # .
    parent.append(0)
    # Linux O_RDONLY | O_DIRECTORY | O_CLOEXEC. Acquire before publication.
    var directory = external_call["openat", c_int](
        c_int(-100), parent.unsafe_ptr(), c_int(0x90000)
    )
    if directory < 0:
        raise Error("cannot open output directory")
    try:
        _stage_and_rename(name, dest, body)
        # Rename consumed the staging name; no rollback or retry from here.
        if external_call["fsync", c_int](directory) != 0:
            raise Error("published-but-sync-unconfirmed")
    finally:
        _ = external_call["close", c_int](directory)


def _stage_and_rename(
    mut name: List[UInt8], dest: List[UInt8], body: List[UInt8]
) raises:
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
            if external_call["fsync", c_int](fd) != 0:
                raise Error("staging fsync failed")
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
