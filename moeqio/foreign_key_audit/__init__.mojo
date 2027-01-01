"""Native diagnostics for a closed, standalone rollback-format SQLite snapshot."""

from std.ffi import c_int, external_call
from std.os.path import isfile, islink, lexists

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Nullable = Optional[_Handle]


@fieldwise_init
struct ForeignKeyViolation(Movable):
    """Foreign key violation with child, rowid, parent, constraint_index."""

    var child: String
    """Child for ForeignKeyViolation."""
    var rowid: Optional[Int64]
    """Rowid for ForeignKeyViolation."""
    var parent: String
    """Parent for ForeignKeyViolation."""
    var constraint_index: Int
    """Constraint index for ForeignKeyViolation."""


def _check(rc: c_int, action: StaticString) raises:
    if rc != 0:
        raise Error(String(action, ": SQLite ", Int(rc)))


def _name(stmt: _Handle, column: c_int) raises -> String:
    var text = external_call["sqlite3_column_text", _Nullable](stmt, column)
    if not text:
        raise Error("foreign_key_check: missing table name")
    var size = external_call["sqlite3_column_bytes", c_int](stmt, column)
    return String(from_utf8=Span(unsafe_ptr=text.take(), length=Int(size)))


def _violations(db: _Handle) raises -> List[ForeignKeyViolation]:
    var stmt: _Nullable = None
    _check(
        external_call["sqlite3_prepare_v2", c_int](
            db,
            "PRAGMA main.foreign_key_check".ptr(),
            c_int(-1),
            Pointer(to=stmt),
            _Nullable(None),
        ),
        "prepare foreign_key_check",
    )
    try:
        var s = stmt.value()
        if external_call["sqlite3_column_count", c_int](s) != 4:
            raise Error("foreign_key_check: unexpected result shape")
        var rows = List[ForeignKeyViolation]()
        while True:
            var rc = external_call["sqlite3_step", c_int](s)
            if rc == 101:  # SQLITE_DONE
                return rows^
            if rc != 100:  # SQLITE_ROW
                raise Error(
                    String("foreign_key_check: step returned ", Int(rc))
                )
            var rowid: Optional[Int64] = None
            if (
                external_call["sqlite3_column_type", c_int](s, c_int(1)) != 5
            ):  # SQLITE_NULL
                rowid = external_call["sqlite3_column_int64", Int64](
                    s, c_int(1)
                )
            rows.append(
                ForeignKeyViolation(
                    _name(s, 0),
                    rowid^,
                    _name(s, 2),
                    Int(
                        external_call["sqlite3_column_int", c_int](s, c_int(3))
                    ),
                )
            )
    finally:
        _check(
            external_call["sqlite3_finalize", c_int](stmt.take()),
            "foreign_key_check",
        )


def audit_foreign_keys(path: String) raises -> List[ForeignKeyViolation]:
    """Caller guarantees a closed independent snapshot, unchanged throughout.

    Args:
        path: Path to use.

    Returns:
        The List[ForeignKeyViolation] result of `audit_foreign_keys`.

    Raises:
        Reported failures include: expected a nonempty filesystem path without NUL; expected a regular snapshot, not a symlink; snapshot has a SQLite sidecar; expected a standalone rollback-format database.
    """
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
    try:
        return _violations(db.value())
    finally:
        _check(external_call["sqlite3_close", c_int](db.take()), "close")
