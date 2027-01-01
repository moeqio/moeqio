"""Audit resume: AuditCursor, AuditBatch, follow."""

from std.ffi import external_call
from moeqio.codec._jsonl_scan import JsonlScanner


@fieldwise_init
struct AuditCursor(Movable):
    """Audit cursor with device, inode, observed, offset."""

    var device: UInt64
    """Device for AuditCursor."""
    var inode: UInt64
    """Inode for AuditCursor."""
    var observed: Int
    """Observed for AuditCursor."""
    var offset: Int
    """Offset for AuditCursor."""


@fieldwise_init
struct AuditBatch(Movable):
    """Audit batch with cursor, records."""

    var cursor: AuditCursor
    """Cursor for AuditBatch."""
    var records: String
    """Records for AuditBatch."""


def _batch(fd: Int32, previous: Optional[AuditCursor]) raises -> AuditBatch:
    var identity = List[UInt64](length=2, fill=0)
    var size = 0
    if (
        external_call["resume_stat", Int32](
            fd, identity.unsafe_ptr(), Pointer(to=size)
        )
        != 0
    ):
        raise Error("stat failed")
    var start = 0
    if previous:
        ref p = previous.value()
        if (
            p.device != identity[0]
            or p.inode != identity[1]
            or p.offset < 0
            or p.observed < p.offset
            or size < p.observed
        ):
            raise Error("cursor mismatch")
        start = p.offset
    if size - start > 1024 * 1024:
        raise Error("unread suffix exceeds budget")
    if external_call["resume_seek", Int32](fd, start) != 0:
        raise Error("invalid offset")
    var data = List[UInt8](length=size - start, fill=0)
    var used = 0
    while used < len(data):
        var n = external_call["rooted_read_chunk", Int](
            fd, data.unsafe_ptr().unsafe_offset(used), UInt(len(data) - used)
        )
        if n <= 0:
            raise Error("short audit file")
        used += n
    var end = used
    while end and data[end - 1] != 10:
        end -= 1
    var scan = JsonlScanner()
    scan.feed(Span(data)[:end])
    if scan^.finish().invalid:
        raise Error("invalid complete record")
    return AuditBatch(
        AuditCursor(identity[0], identity[1], size, start + end),
        String(from_utf8=Span(data)[:end]),
    )


def follow(path: String, previous: Optional[AuditCursor]) raises -> AuditBatch:
    """Follow for audit resume.

    Args:
        path: Path to use.
        previous: Previous (Optional[AuditCursor]).

    Returns:
        The AuditBatch result of `follow`.

    Raises:
        Reported failures include: open failed; close failed.
    """
    var name = path + "\0"
    var fd = external_call["audit_open_regular", Int32](
        name.as_bytes().unsafe_ptr()
    )
    if fd < 0:
        raise Error("open failed")
    var batch: AuditBatch
    try:
        batch = _batch(fd, previous)
    except e:
        _ = external_call["close", Int32](fd)
        raise e^
    if external_call["close", Int32](fd) != 0:
        raise Error("close failed")
    return batch^
