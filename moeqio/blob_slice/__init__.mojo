"""Read-only incremental slices of main.artifacts.payload by SQLite rowid."""

from std.ffi import c_int, external_call

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Nullable = Optional[_Handle]


def _check(rc: c_int, operation: StaticString) raises:
    if rc != 0:
        raise Error(String(operation, ": SQLite ", Int(rc)))


def _open(path: String) raises -> _Handle:
    if not path or 0 in path.as_bytes():
        raise Error("empty SQLite path or embedded NUL")
    var filename = List[UInt8]()
    # Keep relative filenames literal even when SQLite enables URI parsing.
    if not path.startswith("/"):
        filename.extend(String("./").as_bytes())
    filename.extend(path.as_bytes())
    filename.append(0)
    var db: _Nullable = None
    var rc = external_call["sqlite3_open_v2", c_int](
        filename.unsafe_ptr(),
        Pointer(to=db),
        c_int(1),
        _Nullable(None),  # SQLITE_OPEN_READONLY
    )
    if rc != 0 and db:
        _ = external_call["sqlite3_close_v2", c_int](db.take())
    _check(rc, "open database")
    return db.take()


def _read(
    db: _Handle,
    rowid: Int64,
    var offset: Int,
    var length: Int,
    suffix: Bool = False,
) raises -> List[UInt8]:
    var blob: _Nullable = None
    var rc = external_call["sqlite3_blob_open", c_int](
        db,
        "main".ptr(),
        "artifacts".ptr(),
        "payload".ptr(),
        rowid,
        c_int(0),
        Pointer(to=blob),
    )
    _check(rc, "open artifact")
    try:
        var size = Int(external_call["sqlite3_blob_bytes", c_int](blob.value()))
        if suffix:
            length = min(length, size)
            offset = size - length
        # Subtraction avoids overflow and proves both inputs fit SQLite's int ABI.
        if offset > size or length > size - offset:
            raise Error("interval exceeds artifact size")
        var data = List[UInt8](length=length, fill=0)
        if length:
            _check(
                external_call["sqlite3_blob_read", c_int](
                    blob.value(),
                    data.unsafe_ptr(),
                    c_int(length),
                    c_int(offset),
                ),
                "read artifact",
            )
        return data^
    finally:
        _ = external_call["sqlite3_blob_close", c_int](blob.take())


def _validate(offset: Int, length: Int, budget: Int) raises:
    if offset < 0 or length < 0 or length > budget:
        raise Error("negative interval or length over budget")


def read_slice(
    path: String, rowid: Int64, offset: Int, length: Int, budget: Int
) raises -> List[UInt8]:
    """Return exactly length bytes or raise. Zero bytes at EOF is valid.

    Args:
        path: Path to use.
        rowid: Rowid (Int64).
        offset: Offset (Int).
        length: Length (Int).
        budget: Budget (Int).

    Returns:
        The List[UInt8] result of `read_slice`.

    Raises:
        Propagates errors from the underlying blob slice operations.
    """
    _validate(offset, length, budget)
    var db = _open(path)
    try:
        return _read(db, rowid, offset, length)
    finally:
        _ = external_call["sqlite3_close_v2", c_int](db)


def read_suffix(
    path: String, rowid: Int64, length: Int, budget: Int
) raises -> List[UInt8]:
    """Read up to length trailer bytes; the request itself must fit the budget.

    Args:
        path: Path to use.
        rowid: Rowid (Int64).
        length: Length (Int).
        budget: Budget (Int).

    Returns:
        The List[UInt8] result of `read_suffix`.

    Raises:
        Propagates errors from the underlying blob slice operations.
    """
    _validate(0, length, budget)
    var db = _open(path)
    try:
        return _read(db, rowid, 0, length, suffix=True)
    finally:
        _ = external_call["sqlite3_close_v2", c_int](db)


def _exec(db: _Handle, sql: StringLiteral) raises:
    var null = _Nullable(None)
    _check(
        external_call["sqlite3_exec", c_int](db, sql.ptr(), null, null, null),
        sql,
    )


def read_pair(
    path: String,
    row1: Int64,
    offset1: Int,
    length1: Int,
    row2: Int64,
    offset2: Int,
    length2: Int,
    budget: Int,
) raises -> List[UInt8]:
    """Concatenate two slices in request order from one read transaction.

    Args:
        path: Path to use.
        row1: Row1 (Int64).
        offset1: Offset1 (Int).
        length1: Length1 (Int).
        row2: Row2 (Int64).
        offset2: Offset2 (Int).
        length2: Length2 (Int).
        budget: Budget (Int).

    Returns:
        The List[UInt8] result of `read_pair`.

    Raises:
        Propagates errors from the underlying blob slice operations.
    """
    _validate(offset1, length1, budget)
    _validate(offset2, length2, budget - length1)
    var db = _open(path)
    try:
        _exec(db, "BEGIN")
        var first = _read(db, row1, offset1, length1)
        var second = _read(db, row2, offset2, length2)
        _exec(db, "COMMIT")
        first.extend(second^)
        return first^
    finally:
        # Closing also rolls back an unfinished read transaction on failure.
        _ = external_call["sqlite3_close_v2", c_int](db)
