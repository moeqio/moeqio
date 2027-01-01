"""Read-only counts with connection-scoped external cancellation."""
from std.ffi import c_int, external_call

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Null = Optional[_Handle]


@fieldwise_init
struct InterruptReport(Movable):
    """Interrupt report with joined, rows."""

    # None means SQLite interrupted execution, never an estimated count.
    var joined: Optional[Int64]
    """Joined for InterruptReport."""
    var rows: Int64
    """Rows for InterruptReport."""


def _check(rc: c_int, action: StaticString) raises:
    if rc != 0:
        raise Error(String(action, ": SQLite ", Int(rc)))


def _count(
    db: _Handle, sql: StaticString, command: c_int, notice: c_int
) raises -> Optional[Int64]:
    var stmt: _Null = None
    _check(
        external_call["sqlite3_prepare_v2", c_int](
            db, sql.unsafe_ptr(), c_int(-1), Pointer(to=stmt), _Null(None)
        ),
        "prepare count",
    )
    try:
        var rc: c_int
        if command >= 0:
            rc = external_call["interrupt_report_step", c_int](
                stmt.value(), command, notice
            )
        else:
            rc = external_call["sqlite3_step", c_int](stmt.value())
        if rc == 100:  # SQLITE_ROW
            var count = external_call["sqlite3_column_int64", Int64](
                stmt.value(), c_int(0)
            )
            rc = external_call["sqlite3_step", c_int](stmt.value())
            if rc == 101:  # SQLITE_DONE
                return count
        if command >= 0 and rc == 9:  # SQLITE_INTERRUPT
            return None
        raise Error(String("step count: SQLite ", Int(rc)))
    finally:
        # finalize may repeat the step error, including the modeled interrupt.
        _ = external_call["sqlite3_finalize", c_int](stmt.take())


def interrupt_report(
    path: String, command: c_int, notice: c_int
) raises -> InterruptReport:
    """Borrow dedicated FDs. Send one C byte after running notification to cancel.

    Args:
        path: Path to use.
        command: Command (c_int).
        notice: Notice (c_int).

    Returns:
        The InterruptReport result of `interrupt_report`.

    Raises:
        Reported failures include: expected command and notification descriptors; expected nonempty filesystem path without NUL.
    """
    if command < 0 or notice < 0:
        raise Error("expected command and notification descriptors")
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
            command,
            notice,
        )
        var rows = _count(
            db.value(), "SELECT count(*) FROM t", c_int(-1), notice
        )
        return InterruptReport(joined^, rows.value())
    finally:
        _check(external_call["sqlite3_close", c_int](db.take()), "close")
