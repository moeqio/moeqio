"""Read-only counts with an execution-work budget on the cross join only."""
from std.ffi import c_int, external_call

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Null = Optional[_Handle]


@fieldwise_init
struct BudgetReport(Movable):
    """Budget report with joined, rows."""

    # None means SQLite interrupted execution, never an estimated count.
    var joined: Optional[Int64]
    """Joined for BudgetReport."""
    var rows: Int64
    """Rows for BudgetReport."""


def _stop(context: _Null) -> c_int:
    return 1


def _check(rc: c_int, action: StaticString) raises:
    if rc != 0:
        raise Error(String(action, ": SQLite ", Int(rc)))


def _count(
    db: _Handle, sql: StaticString, interval: c_int
) raises -> Optional[Int64]:
    var stmt: _Null = None
    _check(
        external_call["sqlite3_prepare_v2", c_int](
            db, sql.unsafe_ptr(), c_int(-1), Pointer(to=stmt), _Null(None)
        ),
        "prepare count",
    )
    if interval:
        external_call["sqlite3_progress_handler", NoneType](
            db, interval, _stop, _Null(None)
        )
    try:
        var rc = external_call["sqlite3_step", c_int](stmt.value())
        if rc == 100:  # SQLITE_ROW
            var count = external_call["sqlite3_column_int64", Int64](
                stmt.value(), c_int(0)
            )
            rc = external_call["sqlite3_step", c_int](stmt.value())
            if rc == 101:  # SQLITE_DONE
                return count
        if interval and rc == 9:  # SQLITE_INTERRUPT
            return None
        raise Error(String("step count: SQLite ", Int(rc)))
    finally:
        if interval:
            external_call["sqlite3_progress_handler", NoneType](
                db, c_int(0), _stop, _Null(None)
            )
        # finalize may repeat the step error, including the modeled interrupt.
        _ = external_call["sqlite3_finalize", c_int](stmt.take())


def query_budget(path: String, budget: Int) raises -> BudgetReport:
    """Interrupt at the first progress callback (~budget SQLite VM instructions).

    Args:
        path: Path to use.
        budget: Budget (Int).

    Returns:
        The BudgetReport result of `query_budget`.

    Raises:
        Reported failures include: budget must be a positive SQLite C int; expected nonempty filesystem path without NUL.
    """
    if budget < 1 or budget > 2147483647:
        raise Error("budget must be a positive SQLite C int")
    if not path or "\x00" in path:
        raise Error("expected nonempty filesystem path without NUL")
    var filename = path.copy() if path.startswith("/") else String("./", path)
    var db: _Null = None
    var rc = external_call["sqlite3_open_v2", c_int](
        String(filename, "\x00").as_bytes().unsafe_ptr(),
        Pointer(to=db),
        c_int(1),
        _Null(None),
    )  # SQLITE_OPEN_READONLY
    if rc != 0:
        if db:
            _ = external_call["sqlite3_close", c_int](db.take())
        _check(rc, "open")
    try:
        var joined = _count(
            db.value(),
            "SELECT count(*) FROM t AS a CROSS JOIN t AS b CROSS JOIN t AS c",
            c_int(budget),
        )
        var rows = _count(db.value(), "SELECT count(*) FROM t", c_int(0))
        return BudgetReport(joined^, rows.value())
    finally:
        _check(external_call["sqlite3_close", c_int](db.take()), "close")
