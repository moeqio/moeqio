"""One transaction per trusted, compiled-in SQLite migration."""
from std.ffi import c_int, external_call

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Nullable = Optional[_Handle]


def _check(rc: c_int, action: StaticString) raises:
    if rc != 0:
        raise Error(String(action, ": SQLite ", Int(rc)))


def _exec(db: _Handle, sql: String, action: StaticString) raises:
    var terminated = String(sql, "\x00")
    _check(
        external_call["sqlite3_exec", c_int](
            db,
            terminated.as_bytes().unsafe_ptr(),
            _Nullable(None),
            _Nullable(None),
            _Nullable(None),
        ),
        action,
    )


def _read_header(db: _Handle, pragma: StaticString) raises -> Int:
    var terminated = String(pragma, "\x00")
    var stmt: _Nullable = None
    _check(
        external_call["sqlite3_prepare_v2", c_int](
            db,
            terminated.as_bytes().unsafe_ptr(),
            c_int(-1),
            Pointer(to=stmt),
            _Nullable(None),
        ),
        "prepare SQLite header read",
    )
    try:
        var rc = external_call["sqlite3_step", c_int](stmt.value())
        if rc != 100:  # SQLITE_ROW
            raise Error(String("read SQLite header: SQLite ", Int(rc)))
        return Int(
            external_call["sqlite3_column_int", c_int](stmt.value(), c_int(0))
        )
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt.take())


def apply_step(
    path: String,
    base: Int,
    sql: StaticString,
    expected_application_id: Optional[Int] = None,
) raises -> Bool:
    """Apply base -> base+1, or return False if already at base+1.

    If supplied, the application ID must match before either outcome.
    SQL is trusted transactional DDL/DML for main only: no transaction
    control, PRAGMAs, attached databases, or external side effects.

    Args:
        path: Path to use.
        base: Base (Int).
        sql: Sql (StaticString).
        expected_application_id: Expected application id (Optional[Int]). Defaults to None.

    Returns:
        The Bool result of `apply_step`.

    Raises:
        Reported failures include: version step outside SQLite user_version range; expected nonempty path and NUL-free path and SQL.
    """
    if base < 0 or base >= 2147483647:
        raise Error("version step outside SQLite user_version range")
    if not path or "\x00" in path or "\x00" in String(sql):
        raise Error("expected nonempty path and NUL-free path and SQL")
    var filename = String(
        path if path.startswith("/") else String("./", path), "\x00"
    )
    var db: _Nullable = None
    var rc = external_call["sqlite3_open_v2", c_int](
        filename.as_bytes().unsafe_ptr(),
        Pointer(to=db),
        c_int(2),
        _Nullable(None),
    )  # READWRITE, never CREATE
    try:
        _check(rc, "open")
        var conn = db.value()
        _check(
            external_call["sqlite3_busy_timeout", c_int](conn, c_int(5000)),
            "busy timeout",
        )
        _exec(conn, "BEGIN IMMEDIATE", "acquire write transaction")
        if expected_application_id:
            var actual = _read_header(conn, "PRAGMA main.application_id")
            if actual != expected_application_id.value():
                raise Error(
                    String(
                        "unexpected application_id: expected ",
                        expected_application_id.value(),
                        ", found ",
                        actual,
                    )
                )
        var current = _read_header(conn, "PRAGMA main.user_version")
        var target = base + 1
        if current == target:
            _exec(conn, "ROLLBACK", "release write transaction")
            return False
        if current != base:
            raise Error(
                String(
                    "unexpected schema version: expected ",
                    base,
                    ", found ",
                    current,
                )
            )
        _exec(conn, String(sql), "apply schema step")
        _exec(
            conn, String("PRAGMA main.user_version=", target), "advance version"
        )
        _exec(conn, "COMMIT", "commit step")
        return True
    finally:
        # No live statements here. Closing rolls back any uncommitted work,
        # including after a failed COMMIT, without masking the original error.
        if db:
            _ = external_call["sqlite3_close", c_int](db.take())
