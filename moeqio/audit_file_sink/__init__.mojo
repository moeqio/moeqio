"""Audit file sink: append_record."""

from std.ffi import c_int, external_call


def append_record(path: String, line: String) raises:
    """Append one already-formatted LF-terminated record; never replay on error.

    Args:
        path: Path to use.
        line: Line (String).

    Raises:
        Reported failures include: invalid audit path; expected an LF-terminated audit record; expected a single audit record; audit append failed; record may have been partially or fully.
    """
    if path.byte_length() == 0 or "\0" in path:
        raise Error("invalid audit path")
    var data = line.as_bytes()
    if len(data) < 2 or data[len(data) - 1] != 10:
        raise Error("expected an LF-terminated audit record")
    for i in range(len(data) - 1):
        if data[i] == 10 or data[i] == 13:
            raise Error("expected a single audit record")
    var name = path + "\0"
    if (
        external_call["moeqio_audit_file_append", c_int](
            name.as_bytes().unsafe_ptr(), data.unsafe_ptr(), UInt(len(data))
        )
        != 0
    ):
        raise Error(
            "audit append failed; record may have been partially or fully"
            " written"
        )
