"""One read-dependent edit of an existing integer counter in WAL mode."""
from std.ffi import c_int, external_call
from moeqio.storage.sqlite import _Handle, _NullableHandle, _ROW, _DONE, _check


comptime COMMITTED = 0
"""Committed for wal edit."""
comptime BUSY = 5
"""Busy for wal edit."""
comptime STALE_SNAPSHOT = 517
"""Stale snapshot for wal edit."""


def _exec(db: _Handle, sql: String) -> c_int:
    var null = _NullableHandle(None)
    return external_call["sqlite3_exec", c_int](
        db, sql.unsafe_ptr(), null, null, null
    )


struct WalEdit(Movable):
    """Own a deferred transaction pinned by reading counters[id=1]."""

    var _db: _Handle
    var value: Int64
    """Value for WalEdit."""

    def __init__(out self, path: String) raises:
        """Initialize WalEdit using the supplied configuration.

        Args:
            path: Path to use.

        Raises:
            Reported failures include: expected nonempty SQLite path without NUL; expected integer counter 1 in a WAL database.
        """
        if not path or "\0" in path:
            raise Error("expected nonempty SQLite path without NUL")
        var name = String("" if path.startswith("/") else "./", path)
        var db: _NullableHandle = None
        var rc = external_call["sqlite3_open_v2", c_int](
            name.unsafe_ptr(), Pointer(to=db), c_int(2), _NullableHandle(None)
        )  # READWRITE without CREATE; no busy handler
        var initial: Int64
        try:
            _check(rc, "open edit")
            _check(
                external_call["sqlite3_extended_result_codes", c_int](
                    db.value(), c_int(1)
                ),
                "enable extended codes",
            )
            _check(_exec(db.value(), "BEGIN DEFERRED"), "begin edit")
            var stmt: _NullableHandle = None
            _check(
                external_call["sqlite3_prepare_v2", c_int](
                    db.value(),
                    "SELECT value FROM main.counters WHERE id=1 AND"
                    " typeof(value)='integer' AND (SELECT journal_mode FROM"
                    " pragma_journal_mode)='wal'".ptr(),
                    c_int(-1),
                    Pointer(to=stmt),
                    _NullableHandle(None),
                ),
                "prepare counter read",
            )
            try:
                rc = external_call["sqlite3_step", c_int](stmt.value())
                if rc == _DONE:
                    raise Error("expected integer counter 1 in a WAL database")
                if rc != _ROW:
                    _check(rc, "read counter")
                initial = external_call["sqlite3_column_int64", Int64](
                    stmt.value(), c_int(0)
                )
            finally:
                _ = external_call["sqlite3_finalize", c_int](stmt.take())
        except error:
            if db:
                _ = external_call["sqlite3_close_v2", c_int](db.take())
            raise error^
        self._db = db.take()
        self.value = initial

    def __deinit__(deinit self):
        """Deinit for WalEdit."""
        _ = external_call["sqlite3_close_v2", c_int](self._db)

    def active(self) -> Bool:
        """Active for WalEdit.

        Returns:
            The Bool result of `active`.
        """
        return external_call["sqlite3_get_autocommit", c_int](self._db) == 0

    def finish(mut self, replacement: Int64) raises -> Int:
        """Try once. Every reported outcome ends this transaction.

        Args:
            replacement: Replacement (Int64).

        Returns:
            The Int result of `finish`.

        Raises:
            Reported failures include: edit already finished; expected one updated counter.
        """
        if not self.active():
            raise Error("edit already finished")
        try:
            var rc = _exec(
                self._db,
                String(
                    "UPDATE main.counters SET value=",
                    replacement,
                    " WHERE id=1",
                ),
            )
            if rc == 0:
                if external_call["sqlite3_changes", c_int](self._db) != 1:
                    raise Error("expected one updated counter")
                rc = _exec(self._db, "COMMIT")
            if rc == 0:
                return COMMITTED
            if rc != BUSY and rc != STALE_SNAPSHOT:
                _check(rc, "finish edit")
            return Int(rc)
        finally:
            if self.active():
                _check(_exec(self._db, "ROLLBACK"), "rollback edit")
