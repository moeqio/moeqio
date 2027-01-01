"""Bounded reclamation on an existing incremental-auto-vacuum database."""
from std.ffi import c_int, external_call

comptime _DB = Pointer[UInt8, MutUntrackedOrigin]
comptime _Null = Optional[_DB]


def _check(rc: c_int, op: StaticString) raises:
    if rc != 0:
        raise Error(String(op, ": SQLite ", Int(rc)))


def _exec(db: _DB, sql: String) raises:
    # sqlite3_exec drains every row of incremental_vacuum before returning.
    _check(
        external_call["sqlite3_exec", c_int](
            db,
            String(sql, "\x00").as_bytes().unsafe_ptr(),
            _Null(None),
            _Null(None),
            _Null(None),
        ),
        "exec",
    )


def _count(db: _DB, sql: StaticString) raises -> Int:
    var stmt: _Null = None
    _check(
        external_call["sqlite3_prepare_v2", c_int](
            db, sql.unsafe_ptr(), c_int(-1), Pointer(to=stmt), _Null(None)
        ),
        "prepare",
    )
    try:
        if external_call["sqlite3_step", c_int](stmt.value()) != 100:
            raise Error(String(sql, ": expected one result"))
        return Int(
            external_call["sqlite3_column_int64", Int64](stmt.value(), c_int(0))
        )
    finally:
        _check(
            external_call["sqlite3_finalize", c_int](stmt.take()), "finalize"
        )


@fieldwise_init
struct ReclaimResult(Copyable, Movable):
    """Reclaim result with invalid_budget, incremental, pages."""

    var invalid_budget: Bool
    """Invalid budget for ReclaimResult."""
    var incremental: Bool
    """Incremental for ReclaimResult."""
    var pages: Int
    """Pages for ReclaimResult."""


def reclaim_pages(path: String, budget: Int) raises -> ReclaimResult:
    """Return committed freelist pages removed, not a physical file-size delta.

    Args:
        path: Path to use.
        budget: Budget (Int).

    Returns:
        The ReclaimResult result of `reclaim_pages`.

    Raises:
        Reported failures include: expected a nonempty filesystem path without NUL; unexpected freelist delta.
    """
    if budget <= 0:
        return ReclaimResult(True, False, 0)
    if not path or "\x00" in path:
        raise Error("expected a nonempty filesystem path without NUL")
    var source = path.copy() if path.startswith("/") else String("./", path)
    var db: _Null = None
    var rc = external_call["sqlite3_open_v2", c_int](
        String(source, "\x00").as_bytes().unsafe_ptr(),
        Pointer(to=db),
        c_int(2),
        _Null(None),
    )  # READWRITE, never CREATE
    try:
        _check(rc, "open")
        # One writer snapshot for mode, both counts, and the reclamation.
        _exec(db.value(), "BEGIN IMMEDIATE")
        if _count(db.value(), "PRAGMA main.auto_vacuum") != 2:
            return ReclaimResult(False, False, 0)
        var before = _count(db.value(), "PRAGMA main.freelist_count")
        # SQLite parses the PRAGMA argument as a positive signed 32-bit int.
        var limit = min(budget, 2147483647)
        _exec(db.value(), String("PRAGMA main.incremental_vacuum(", limit, ")"))
        var removed = before - _count(db.value(), "PRAGMA main.freelist_count")
        if not 0 <= removed <= limit:
            raise Error("unexpected freelist delta")
        _exec(db.value(), "COMMIT")
        return ReclaimResult(False, True, removed)
    finally:
        # Closing our only handle rolls back any uncommitted work.
        if db:
            _check(external_call["sqlite3_close", c_int](db.take()), "close")
