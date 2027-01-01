"""Native diagnostics for a closed, standalone rollback-format SQLite snapshot."""

from std.ffi import c_int, external_call
from std.os.path import isfile, islink, lexists

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Nullable = Optional[_Handle]


@fieldwise_init
struct SQLiteHealth(Copyable, Movable):
    """Sqlite health with integrity_ok, foreign_key_violations."""

    var integrity_ok: Bool
    """Integrity ok for SQLiteHealth."""
    var foreign_key_violations: Int
    """Foreign key violations for SQLiteHealth."""

    def healthy(self) -> Bool:
        """Healthy for SQLiteHealth.

        Returns:
            The Bool result of `healthy`.
        """
        return self.integrity_ok and self.foreign_key_violations == 0


def _check(rc: c_int, action: StaticString) raises:
    if rc != 0:
        raise Error(String(action, ": SQLite ", Int(rc)))


def _scan[integrity: Bool](db: _Handle, sql: String) raises -> Int:
    var stmt: _Nullable = None
    _check(
        external_call["sqlite3_prepare_v2", c_int](
            db,
            sql.as_bytes().unsafe_ptr(),
            c_int(sql.byte_length()),
            Pointer(to=stmt),
            _Nullable(None),
        ),
        "prepare",
    )
    try:
        # Unknown PRAGMAs can silently produce an empty result.
        if external_call["sqlite3_column_count", c_int](stmt.value()) != c_int(
            1 if integrity else 4
        ):
            raise Error(String(sql, ": unexpected result shape"))
        var rows = 0
        var ok = False
        while True:
            var rc = external_call["sqlite3_step", c_int](stmt.value())
            if rc == 101:  # SQLITE_DONE, not merely the first SQLITE_ROW
                break
            if rc != 100:
                raise Error(String(sql, ": step returned ", Int(rc)))
            rows += 1
            comptime if integrity:
                var text = external_call["sqlite3_column_text", _Nullable](
                    stmt.value(), c_int(0)
                )
                if not text:
                    raise Error("integrity_check: missing result text")
                var size = external_call["sqlite3_column_bytes", c_int](
                    stmt.value(), c_int(0)
                )
                ok = (
                    size == 2
                    and text.value()[unsafe_offset=0] == 111
                    and text.value()[unsafe_offset=1] == 107
                )
        comptime if integrity:
            if not rows:
                raise Error("integrity_check: missing result row")
            return Int(not (rows == 1 and ok))
        else:
            return rows
    finally:
        _check(
            external_call["sqlite3_finalize", c_int](stmt.take()), "finalize"
        )


def _open_snapshot(path: String) raises -> _Handle:
    if not path or "\x00" in path:
        raise Error("expected a nonempty filesystem path without NUL")
    var source = path.copy() if path.startswith("/") else String("./", path)
    if islink(source) or not isfile(source):
        raise Error("expected a regular snapshot, not a symlink")
    for suffix in ["-wal", "-shm", "-journal"]:
        if lexists(String(source, suffix)):
            raise Error("snapshot has a SQLite sidecar")
    # READONLY alone does not prevent WAL shared-memory writes. Reject WAL
    # before handing the filename to SQLite; no recovery or immutable bypass.
    with open(source, "r") as file:
        var header = file.read_bytes(100)
        if len(header) != 100 or header[18] != 1 or header[19] != 1:
            raise Error("expected a standalone rollback-format database")
    var db: _Nullable = None
    var rc = external_call["sqlite3_open_v2", c_int](
        String(source, "\x00").as_bytes().unsafe_ptr(),
        Pointer(to=db),
        c_int(1),
        _Nullable(None),
    )  # SQLITE_OPEN_READONLY, ordinary locking VFS
    if rc != 0:
        if db:
            _ = external_call["sqlite3_close", c_int](db.take())
        _check(rc, "open")
    return db.take()


def _scan_table_copy(source: _Handle, sql: String) raises -> Bool:
    var memory: _Nullable = None
    var rc = external_call["sqlite3_open", c_int](
        ":memory:".ptr(), Pointer(to=memory)
    )
    if rc != 0:
        if memory:
            _ = external_call["sqlite3_close", c_int](memory.take())
        _check(rc, "open memory database")
    var db = memory.take()
    try:
        var backup = external_call["sqlite3_backup_init", _Nullable](
            db, "main".ptr(), source, "main".ptr()
        )
        if not backup:
            raise Error("could not initialize memory backup")
        rc = external_call["sqlite3_backup_step", c_int](
            backup.value(), c_int(-1)
        )
        _check(
            external_call["sqlite3_backup_finish", c_int](backup.take()),
            "finish memory backup",
        )
        if rc != 101:
            raise Error(String("incomplete memory backup: SQLite ", Int(rc)))
        return _scan[True](db, sql) == 0
    finally:
        _check(
            external_call["sqlite3_close", c_int](db), "close memory database"
        )


def _positive_pragma(db: _Handle, sql: String) raises -> Int:
    var stmt: _Nullable = None
    _check(
        external_call["sqlite3_prepare_v2", c_int](
            db,
            sql.as_bytes().unsafe_ptr(),
            c_int(sql.byte_length()),
            Pointer(to=stmt),
            _Nullable(None),
        ),
        "prepare copy geometry",
    )
    try:
        if external_call["sqlite3_step", c_int](stmt.value()) != 100:
            raise Error("missing copy geometry")
        var n = external_call["sqlite3_column_int64", Int64](
            stmt.value(), c_int(0)
        )
        if n <= 0 or external_call["sqlite3_step", c_int](stmt.value()) != 101:
            raise Error("invalid copy geometry")
        return Int(n)
    finally:
        _check(
            external_call["sqlite3_finalize", c_int](stmt.take()),
            "finalize copy geometry",
        )


def check_table_integrity(
    path: String, name: String, max_copy_bytes: Int = -1
) raises -> Bool:
    """Check table integrity for sqlite check.

    Args:
        path: Path to use.
        name: Name (String).
        max_copy_bytes: Max copy bytes (Int). Defaults to -1.

    Returns:
        The Bool result of `check_table_integrity`.

    Raises:
        Reported failures include: expected a nonempty table name without NUL; numeric-prefixed integrity_check argument is ambiguous; invalid copy budget; snapshot exceeds copy budget.
    """
    if not name or "\x00" in name:
        raise Error("expected a nonempty table name without NUL")
    # SQLite also accepts an error-count argument, even when quoted.
    var bytes = name.as_bytes()
    var i = Int(bytes[0] == 43 or bytes[0] == 45)
    if i < len(bytes) and bytes[i] >= 48 and bytes[i] <= 57:
        raise Error("numeric-prefixed integrity_check argument is ambiguous")
    var sql = String(
        "PRAGMA main.integrity_check('", name.replace("'", "''"), "')"
    )
    var db = _open_snapshot(path)
    try:
        # The existing caller contract excludes writes throughout the check.
        if max_copy_bytes < -1:
            raise Error("invalid copy budget")
        if max_copy_bytes >= 0:
            var page_size = _positive_pragma(db, "PRAGMA main.page_size")
            var pages = _positive_pragma(db, "PRAGMA main.page_count")
            if pages > max_copy_bytes // page_size:
                raise Error("snapshot exceeds copy budget")
        return _scan_table_copy(db, sql)
    finally:
        _check(external_call["sqlite3_close", c_int](db), "close")


def check_sqlite(path: String) raises -> SQLiteHealth:
    """Caller guarantees a closed independent snapshot, unchanged throughout.

    Args:
        path: Path to use.

    Returns:
        The SQLiteHealth result of `check_sqlite`.

    Raises:
        Propagates errors from the underlying sqlite check operations.
    """
    var db = _open_snapshot(path)
    try:
        var errors = _scan[True](db, "PRAGMA main.integrity_check")
        var orphans = _scan[False](db, "PRAGMA main.foreign_key_check")
        return SQLiteHealth(errors == 0, orphans)
    finally:
        _check(external_call["sqlite3_close", c_int](db), "close")
