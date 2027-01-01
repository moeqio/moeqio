"""Atomic incremental replacement of an existing main.artifacts.payload."""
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


def _allocate(db: _Handle, rowid: Int64, length: Int) raises:
    var stmt: _Nullable = None
    _check(
        external_call["sqlite3_prepare_v2", c_int](
            db,
            "UPDATE main.artifacts SET payload=zeroblob(?1) WHERE rowid=?2".ptr(),
            c_int(-1),
            Pointer(to=stmt),
            _Nullable(None),
        ),
        "prepare update",
    )
    try:
        _check(
            external_call["sqlite3_bind_int", c_int](
                stmt.value(), c_int(1), c_int(length)
            ),
            "bind size",
        )
        _check(
            external_call["sqlite3_bind_int64", c_int](
                stmt.value(), c_int(2), rowid
            ),
            "bind rowid",
        )
        var rc = external_call["sqlite3_step", c_int](stmt.value())
        if rc != 101:  # SQLITE_DONE
            raise Error(String("allocate artifact: SQLite ", Int(rc)))
        if external_call["sqlite3_changes", c_int](db) != 1:
            raise Error("artifact row not updated")
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt.take())


def replace_blob(
    path: String, rowid: Int64, length: Int, cap: Int, fd: c_int
) raises -> Int:
    """Consume a borrowed blocking FD through EOF; return peak buffered input after commit.

    Args:
        path: Path to use.
        rowid: Rowid (Int64).
        length: Length (Int).
        cap: Cap (Int).
        fd: Fd (c_int).

    Returns:
        The Int result of `replace_blob`.

    Raises:
        Reported failures include: empty SQLite path or embedded NUL; invalid artifact length or buffer cap; input read failed; truncated artifact; excess artifact input.
    """
    if not path or 0 in path.as_bytes():
        raise Error("empty SQLite path or embedded NUL")
    if length < 0 or length > 2147483647 or cap < 1:
        raise Error("invalid artifact length or buffer cap")
    var filename = List[UInt8]()
    # DB names a filesystem entry, even on URI-enabled SQLite builds.
    if not path.startswith("/"):
        filename.extend("./".as_bytes())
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
        _allocate(db.value(), rowid, length)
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
        var peak = 0
        try:
            var buf = List[UInt8](length=min(cap, max(1, length)), fill=0)
            var offset = 0
            while offset < length:
                var n = external_call["read", Int](
                    fd, buf.unsafe_ptr(), min(len(buf), length - offset)
                )
                if n < 0:
                    raise Error("input read failed")
                if n == 0:
                    raise Error("truncated artifact")
                peak = max(peak, n)
                _check(
                    external_call["sqlite3_blob_write", c_int](
                        blob.value(), buf.unsafe_ptr(), c_int(n), c_int(offset)
                    ),
                    "write artifact",
                )
                offset += n
            var extra = external_call["read", Int](fd, buf.unsafe_ptr(), Int(1))
            if extra < 0:
                raise Error("input read failed")
            if extra:
                raise Error("excess artifact input")
        finally:
            _check(
                external_call["sqlite3_blob_close", c_int](blob.take()),
                "close artifact",
            )
        _exec(db.value(), "COMMIT")
        return peak
    finally:
        # Closing this private connection rolls back any uncommitted transaction.
        if db:
            _ = external_call["sqlite3_close_v2", c_int](db.take())
