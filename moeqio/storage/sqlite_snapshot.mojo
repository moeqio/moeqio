"""Read-only, live snapshot of an existing SQLite entries store."""
from std.ffi import c_int, external_call
from moeqio.storage.sqlite import _Handle, _NullableHandle, _ROW, _DONE, _check


struct SQLiteReadSnapshot(Movable):
    """Own one sequential reader. Closing the connection ends the transaction.
    """

    var _db: _Handle

    def __init__(out self, path: String) raises:
        """Initialize SQLiteReadSnapshot using the supplied configuration.

        Args:
            path: Path to use.

        Raises:
            Reported failures include: expected nonempty SQLite path without NUL.
        """
        if not path or "\x00" in path:
            raise Error("expected nonempty SQLite path without NUL")
        # A filesystem path, never a SQLite URI or special memory filename.
        var name = String("" if path.startswith("/") else "./", path, "\x00")
        var db: _NullableHandle = None
        var null = _NullableHandle(None)
        var rc = external_call["sqlite3_open_v2", c_int](
            name.as_bytes().unsafe_ptr(), Pointer(to=db), c_int(1), null
        )  # SQLITE_OPEN_READONLY, ordinary locking VFS
        try:
            _check(rc, "open read snapshot")
            # Deferred BEGIN alone would not acquire the snapshot. Step a real
            # read, including on an empty table, before returning the owner.
            _check(
                external_call["sqlite3_exec", c_int](
                    db.value(),
                    "BEGIN; SELECT key, value FROM entries LIMIT 1".ptr(),
                    null,
                    null,
                    null,
                ),
                "pin read snapshot",
            )
        except error:
            if db:
                _ = external_call["sqlite3_close_v2", c_int](db.take())
            raise error^
        self._db = db.take()

    def __deinit__(deinit self):
        """Deinit for SQLiteReadSnapshot."""
        _ = external_call["sqlite3_close_v2", c_int](self._db)

    def get(self, key: String) raises -> Optional[String]:
        """Return owned UTF-8 text, or None for an absent key.

        Args:
            key: Lookup key.

        Returns:
            The Optional[String] result of `get`.

        Raises:
            Reported failures include: SQLite text parameter too large; SQLite returned NULL for a required value.
        """
        var bytes = key.as_bytes()
        if len(bytes) > 2147483647:
            raise Error("SQLite text parameter too large")
        var stmt: _NullableHandle = None
        _check(
            external_call["sqlite3_prepare_v2", c_int](
                self._db,
                "SELECT value FROM entries WHERE key = ?1".ptr(),
                c_int(-1),
                Pointer(to=stmt),
                _NullableHandle(None),
            ),
            "prepare snapshot lookup",
        )
        try:
            _check(
                external_call["moeqio_sqlite_bind_text", c_int](
                    stmt.value(),
                    c_int(1),
                    bytes.unsafe_ptr(),
                    c_int(len(bytes)),
                ),
                "bind snapshot key",
            )
            var rc = external_call["sqlite3_step", c_int](stmt.value())
            if rc == _DONE:
                return None
            if rc != _ROW:
                _check(rc, "read snapshot")
            var text = external_call["sqlite3_column_text", _NullableHandle](
                stmt.value(), c_int(0)
            )
            if not text:
                _check(
                    external_call["sqlite3_errcode", c_int](self._db),
                    "read text",
                )
                raise Error("SQLite returned NULL for a required value")
            var size = external_call["sqlite3_column_bytes", c_int](
                stmt.value(), c_int(0)
            )
            return String(
                from_utf8=Span(unsafe_ptr=text.take(), length=Int(size))
            )
        finally:
            _ = external_call["sqlite3_finalize", c_int](stmt.take())
