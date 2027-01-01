"""Child-first import into an existing parent(id), child(id,p) schema."""
from std.ffi import c_int, external_call

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Nullable = Optional[_Handle]
comptime _CONSTRAINT = c_int(19)


@fieldwise_init
struct Child(Copyable, Movable):
    """Child with id, parent_id."""

    var id: Int64
    """Id for Child."""
    var parent_id: Int64
    """Parent id for Child."""


def _check(rc: c_int, operation: StaticString) raises:
    if rc != 0:
        raise Error(String(operation, ": SQLite ", Int(rc)))


def _exec(db: _Handle, sql: StaticString) -> c_int:
    return external_call["sqlite3_exec", c_int](
        db, sql.unsafe_ptr(), _Nullable(None), _Nullable(None), _Nullable(None)
    )


def _insert[
    children_first: Bool
](db: _Handle, children: List[Child], parents: List[Int64]) raises -> c_int:
    var sql: StaticString = (
        "INSERT INTO child(id,p) VALUES (?,?)" if children_first else "INSERT INTO parent(id) VALUES (?)"
    )
    var stmt: _Nullable = None
    _check(
        external_call["sqlite3_prepare_v2", c_int](
            db, sql.unsafe_ptr(), c_int(-1), Pointer(to=stmt), _Nullable(None)
        ),
        "prepare insert",
    )
    try:
        for i in range(len(children) if children_first else len(parents)):
            var id: Int64
            comptime if children_first:
                id = children[i].id
                _check(
                    external_call["sqlite3_bind_int64", c_int](
                        stmt.value(), c_int(2), children[i].parent_id
                    ),
                    "bind parent reference",
                )
            else:
                id = parents[i]
            _check(
                external_call["sqlite3_bind_int64", c_int](
                    stmt.value(), c_int(1), id
                ),
                "bind id",
            )
            var rc = external_call["sqlite3_step", c_int](stmt.value())
            if rc != 101:  # SQLITE_DONE
                return rc
            _check(
                external_call["sqlite3_reset", c_int](stmt.value()),
                "reset insert",
            )
        return 0
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt.take())


def import_batch(
    path: String, children: List[Child], parents: List[Int64]
) raises -> Bool:
    """True after commit, False on constraint rejection; other SQLite failures raise.

    Args:
        path: Path to use.
        children: Children (List[Child]).
        parents: Parents (List[Int64]).

    Returns:
        The Bool result of `import_batch`.

    Raises:
        Reported failures include: invalid database path.
    """
    if not path or "\x00" in path:
        raise Error("invalid database path")
    var db: _Nullable = None
    var rc = external_call["sqlite3_open_v2", c_int](
        String(path, "\x00").as_bytes().unsafe_ptr(),
        Pointer(to=db),
        c_int(2),
        _Nullable(None),
    )  # READWRITE, never CREATE
    try:
        _check(rc, "open")
        var conn = db.value()
        _check(_exec(conn, "PRAGMA foreign_keys=ON"), "enable foreign keys")
        _check(_exec(conn, "BEGIN IMMEDIATE"), "begin")
        try:
            _check(
                _exec(conn, "PRAGMA defer_foreign_keys=ON"),
                "defer foreign keys",
            )
            rc = _insert[True](conn, children, parents)
            if rc == 0:
                rc = _insert[False](conn, children, parents)
            if rc == 0:
                rc = _exec(conn, "COMMIT")
            if rc == _CONSTRAINT:
                return False
            _check(rc, "import batch")
            return True
        finally:
            # A failed deferred COMMIT normally leaves the transaction open.
            if not external_call["sqlite3_get_autocommit", c_int](conn):
                _check(_exec(conn, "ROLLBACK"), "rollback")
    finally:
        if db:
            _ = external_call["sqlite3_close", c_int](db.take())
