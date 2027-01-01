"""One no-wait TRUNCATE or PASSIVE checkpoint on an existing SQLite main database."""

from std.ffi import c_int, external_call

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Null = Optional[_Handle]


@fieldwise_init
struct CheckpointReport(Copyable, Movable):
    """Checkpoint report with blocked, log_frames, checkpointed_frames."""

    var blocked: Bool
    """Blocked for CheckpointReport."""
    var log_frames: Int
    """Log frames for CheckpointReport."""
    var checkpointed_frames: Int
    """Checkpointed frames for CheckpointReport."""


def _check(rc: c_int, operation: StaticString) raises:
    if rc != 0:
        raise Error(String(operation, ": SQLite ", Int(rc)))


def truncate_checkpoint(path: String) raises -> CheckpointReport:
    """Try once without waiting on locks. Never enable WAL or create a database.

    Args:
        path: Path to use.

    Returns:
        The CheckpointReport result of `truncate_checkpoint`.

    Raises:
        Propagates errors from the underlying wal maintenance operations.
    """
    return _checkpoint(path, "PRAGMA main.wal_checkpoint(TRUNCATE)")


def passive_checkpoint(path: String) raises -> CheckpointReport:
    """Copy available frames without waiting for readers or truncating the WAL.

    Args:
        path: Path to use.

    Returns:
        The CheckpointReport result of `passive_checkpoint`.

    Raises:
        Propagates errors from the underlying wal maintenance operations.
    """
    return _checkpoint(path, "PRAGMA main.wal_checkpoint(PASSIVE)")


def _checkpoint(path: String, sql: StaticString) raises -> CheckpointReport:
    if not path or "\0" in path:
        raise Error("invalid SQLite path")
    var db: _Null = None
    # SQLITE_OPEN_READWRITE, no CREATE. A fresh connection has no busy handler.
    var rc = external_call["sqlite3_open_v2", c_int](
        path.unsafe_ptr(), Pointer(to=db), c_int(2), _Null(None)
    )
    try:
        _check(rc, "open")
        var stmt: _Null = None
        _check(
            external_call["sqlite3_prepare_v2", c_int](
                db.value(),
                sql.unsafe_ptr(),
                c_int(-1),
                Pointer(to=stmt),
                _Null(None),
            ),
            "prepare checkpoint",
        )
        try:
            var s = stmt.value()
            rc = external_call["sqlite3_step", c_int](s)
            if rc != 100:  # SQLITE_ROW
                raise Error(
                    String("checkpoint returned no report: SQLite ", Int(rc))
                )
            var busy = external_call["sqlite3_column_int", c_int](s, c_int(0))
            var log = external_call["sqlite3_column_int", c_int](s, c_int(1))
            var copied = external_call["sqlite3_column_int", c_int](s, c_int(2))
            if not busy and log < 0:
                raise Error("main database is not in WAL mode")
            return CheckpointReport(busy != 0, Int(log), Int(copied))
        finally:
            _ = external_call["sqlite3_finalize", c_int](stmt.take())
    finally:
        if db:
            _ = external_call["sqlite3_close_v2", c_int](db.take())
