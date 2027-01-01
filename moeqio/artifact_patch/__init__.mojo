"""Atomic incremental patching of an existing main.artifacts.payload."""
from std.ffi import c_int, external_call

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Nullable = Optional[_Handle]


def _check(rc: c_int, operation: StaticString) raises:
    if rc != 0:
        raise Error(String(operation, ": SQLite ", Int(rc)))


def _exec(db: _Handle, sql: StaticString) raises:
    _check(
        external_call["sqlite3_exec", c_int](
            db,
            sql.unsafe_ptr(),
            _Nullable(None),
            _Nullable(None),
            _Nullable(None),
        ),
        sql,
    )


@fieldwise_init
struct BytePatch(Movable):
    """Byte patch with offset, data."""

    var offset: Int
    """Offset for BytePatch."""
    var data: List[UInt8]
    """Data for BytePatch."""


def patch_blob(path: String, rowid: Int64, edits: List[BytePatch]) raises:
    """Commit edits in order on one existing artifact, or discard the entire batch.

    Args:
        path: Path to use.
        rowid: Rowid (Int64).
        edits: Edits (List[BytePatch]).

    Raises:
        Reported failures include: empty SQLite path or embedded NUL; patch outside artifact.
    """
    if not path or 0 in path.as_bytes():
        raise Error("empty SQLite path or embedded NUL")
    var filename = List[UInt8]()
    filename.extend(path.as_bytes())
    filename.append(0)
    var db: _Nullable = None
    var rc = external_call["sqlite3_open_v2", c_int](
        filename.unsafe_ptr(),
        Pointer(to=db),
        c_int(2),
        _Nullable(None),  # READWRITE, no CREATE
    )
    try:
        _check(rc, "open database")
        _exec(db.value(), "BEGIN IMMEDIATE")
        var blob: _Nullable = None
        _check(
            external_call["sqlite3_blob_open", c_int](
                db.value(),
                "main".ptr(),
                "artifacts".ptr(),
                "payload".ptr(),
                rowid,
                c_int(1),
                Pointer(to=blob),
            ),
            "open artifact",
        )
        try:
            var size = Int(
                external_call["sqlite3_blob_bytes", c_int](blob.value())
            )
            for i in range(len(edits)):
                ref edit = edits[i]
                var offset = edit.offset
                var n = len(edit.data)
                if offset < 0 or offset > size or n > size - offset:
                    raise Error("patch outside artifact")
                if n:
                    _check(
                        external_call["sqlite3_blob_write", c_int](
                            blob.value(),
                            edit.data.unsafe_ptr(),
                            c_int(n),
                            c_int(offset),
                        ),
                        "write artifact",
                    )
        finally:
            _check(
                external_call["sqlite3_blob_close", c_int](blob.take()),
                "close artifact",
            )
        _exec(db.value(), "COMMIT")
    finally:
        # Closing this private connection rolls back any uncommitted transaction.
        if db:
            _ = external_call["sqlite3_close_v2", c_int](db.take())
