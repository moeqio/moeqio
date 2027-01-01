"""Connection-local invalidation for a live config row count."""
from std.ffi import c_int, external_call

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
comptime _Nullable = Optional[_Handle]


struct InventoryWatch(Movable):
    """Inventory watch with _db, _observed."""

    var _db: _Handle
    var _observed: Optional[Int64]

    def __init__(out self, path: String) raises:
        """Initialize InventoryWatch using the supplied configuration.

        Args:
            path: Path to use.

        Raises:
            Reported failures include: invalid database path.
        """
        if not path or "\0" in path:
            raise Error("invalid database path")
        var filename = path.copy() if path.startswith("/") else String(
            "./", path
        )
        var db: _Nullable = None
        var rc = external_call["sqlite3_open_v2", c_int](
            String(filename, "\0").as_bytes().unsafe_ptr(),
            Pointer(to=db),
            c_int(1),
            _Nullable(None),
        )  # SQLITE_OPEN_READONLY
        if rc != 0:
            if db:
                _ = external_call["sqlite3_close", c_int](db.take())
            raise Error(String("open database: SQLite ", Int(rc)))
        self._db = db.take()
        self._observed = None

    def __deinit__(deinit self):
        """Deinit for InventoryWatch."""
        _ = external_call["sqlite3_close", c_int](self._db)

    def _scalar(self, sql: StaticString) raises -> Int64:
        var stmt: _Nullable = None
        var rc = external_call["sqlite3_prepare_v2", c_int](
            self._db,
            sql.unsafe_ptr(),
            c_int(-1),
            Pointer(to=stmt),
            _Nullable(None),
        )
        if rc != 0:
            raise Error(String("prepare ", sql, ": SQLite ", Int(rc)))
        try:
            rc = external_call["sqlite3_step", c_int](stmt.value())
            if rc != 100:
                raise Error(String("read ", sql, ": SQLite ", Int(rc)))
            return external_call["sqlite3_column_int64", Int64](
                stmt.value(), c_int(0)
            )
        finally:
            _ = external_call["sqlite3_finalize", c_int](stmt.take())

    def poll(mut self) raises -> Optional[Int64]:
        """Poll for InventoryWatch.

        Returns:
            The Optional[Int64] result of `poll`.

        Raises:
            Propagates errors from the underlying inventory watch operations.
        """
        var token = self._scalar("PRAGMA main.data_version")
        if self._observed and self._observed.value() == token:
            return None
        var count = self._scalar("SELECT count(*) FROM main.configs")
        # A commit during refresh must still invalidate the next poll.
        self._observed = token
        return count
