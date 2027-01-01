"""Concrete offline SQLite store; no generic driver or ORM contract."""

from std.ffi import c_int, external_call

comptime _Handle = Pointer[UInt8, MutUntrackedOrigin]
# Optional[Pointer] is the nullable C pointer representation at the C boundary.
comptime _NullableHandle = Optional[_Handle]
comptime _OK = c_int(0)
comptime _BUSY = c_int(5)
comptime _OPEN_READWRITE = c_int(2)
comptime _OPEN_CREATE = c_int(4)
comptime _ROW = c_int(100)
comptime _DONE = c_int(101)


@fieldwise_init
struct Entry(Movable):
    """Entry with key, value."""

    var key: String
    """Key for Entry."""
    var value: String
    """Value for Entry."""


def _check(rc: c_int, operation: StaticString) raises:
    if rc != _OK:
        var text = external_call["sqlite3_errstr", _Handle](rc)
        var size = external_call["strlen", UInt](text)
        var detail = StringSpan(
            unsafe_from_utf8=Span(unsafe_ptr=text, length=Int(size))
        )
        if rc == _BUSY:
            raise Error(String(operation, ": SQLite 5 (SQLITE_BUSY): ", detail))
        raise Error(String(operation, ": SQLite ", Int(rc), ": ", detail))


@fieldwise_init
struct BatchResult(Movable):
    """Per-input counts returned only after successful commit."""

    var inserted: Int
    """New keys."""
    var updated: Int
    """Existing values changed by upsert."""
    var replayed: Int
    """Exact repeats, including within this batch."""


struct SQLiteStore(Movable):
    """Own one connection. Use sequentially; separate callers open their own."""

    var _db: _Handle

    def __init__(out self, path: String, create: Bool = False) raises:
        """Initialize SQLiteStore using the supplied configuration.

        Args:
            path: Path to use.
            create: Create (Bool). Defaults to False.

        Raises:
            Reported failures include: SQLite path contains NUL; SQLite path is empty.
        """
        # SQLite receives a NUL-terminated filename, unlike bound text values.
        var filename = List[UInt8]()
        for byte in path.as_bytes():
            if byte == 0:
                raise Error("SQLite path contains NUL")
            filename.append(byte)
        if not filename:
            raise Error("SQLite path is empty")
        filename.append(0)
        var db: _NullableHandle = None
        var flags = _OPEN_READWRITE | (_OPEN_CREATE if create else c_int(0))
        var rc = external_call["sqlite3_open_v2", c_int](
            filename.unsafe_ptr(), Pointer(to=db), flags, _NullableHandle(None)
        )
        if rc != _OK:
            if db:
                _ = external_call["sqlite3_close_v2", c_int](db.take())
            _check(rc, "open")
        self._db = db.take()

    def __deinit__(deinit self):
        """Deinit for SQLiteStore."""
        _ = external_call["sqlite3_close_v2", c_int](self._db)

    def _prepare(self, sql: StaticString) raises -> _Handle:
        var stmt: _NullableHandle = None
        var rc = external_call["sqlite3_prepare_v2", c_int](
            self._db,
            sql.unsafe_ptr(),
            c_int(-1),
            Pointer(to=stmt),
            _NullableHandle(None),
        )
        _check(rc, "prepare")
        return stmt.take()

    def _exec(self, sql: StaticString, operation: StaticString) raises:
        var stmt = self._prepare(sql)
        try:
            var rc = external_call["sqlite3_step", c_int](stmt)
            if rc != _DONE:
                _check(rc, operation)
        finally:
            _ = external_call["sqlite3_finalize", c_int](stmt)

    def initialize(self) raises:
        """Initialize for SQLiteStore.

        Raises:
            Propagates errors from the underlying sqlite operations.
        """
        self._exec(
            (
                "CREATE TABLE IF NOT EXISTS entries (key TEXT PRIMARY KEY NOT"
                " NULL, value TEXT NOT NULL)"
            ),
            "initialize",
        )

    def _bind(self, stmt: _Handle, index: c_int, input: String) raises:
        var bytes = input.as_bytes()
        if len(bytes) > 2147483647:
            raise Error("SQLite text parameter too large")
        _check(
            external_call["moeqio_sqlite_bind_text", c_int](
                stmt, index, bytes.unsafe_ptr(), c_int(len(bytes))
            ),
            "bind",
        )

    def write_batch(self, entries: List[Entry]) raises:
        """Insert all entries in one transaction; duplicate keys are errors.

        Args:
            entries: Entries (List[Entry]).

        Raises:
            Propagates errors from the underlying sqlite operations.
        """
        self._exec("BEGIN IMMEDIATE", "begin")
        try:
            var stmt = self._prepare(
                "INSERT INTO entries (key, value) VALUES (?1, ?2)"
            )
            try:
                for i in range(len(entries)):
                    self._bind(stmt, 1, entries[i].key)
                    self._bind(stmt, 2, entries[i].value)
                    var rc = external_call["sqlite3_step", c_int](stmt)
                    if rc != _DONE:
                        _check(rc, "insert")
                    _check(external_call["sqlite3_reset", c_int](stmt), "reset")
            finally:
                _ = external_call["sqlite3_finalize", c_int](stmt)
            self._exec("COMMIT", "commit")
        except error:
            # Some SQLite errors already end the transaction. In particular,
            # COMMIT returning BUSY does not, so it goes through rollback too.
            if not external_call["sqlite3_get_autocommit", c_int](self._db):
                self._exec("ROLLBACK", "rollback")
            raise error^

    def upsert_batch(self, entries: List[Entry]) raises -> BatchResult:
        """Apply records in order in one immediate transaction.

        Args:
            entries: Key-value pairs; later duplicates see earlier changes.

        Returns:
            Counts of committed inserts, replacements and identical replays.

        Raises:
            If the transaction, lookup or write fails; attempts rollback on error."""
        self._exec("BEGIN IMMEDIATE", "begin")
        try:
            var counts = BatchResult(0, 0, 0)
            for i in range(len(entries)):
                ref row = entries[i]
                var old = self.get(row.key)
                if not old:
                    if not self.insert_if_absent(row.key, row.value):
                        raise Error("SQLite insert failed")
                    counts.inserted += 1
                elif old.value() == row.value:
                    counts.replayed += 1
                else:
                    if not self.update_existing(row.key, row.value):
                        raise Error("SQLite update failed")
                    counts.updated += 1
            self._exec("COMMIT", "commit")
            return counts^
        except error:
            self._rollback()
            raise error^

    def cursor(self, namespace: String) raises -> Optional[String]:
        """Read the stored progress marker.

        Args:
            namespace: Independent cursor identifier.

        Returns:
            Opaque token or None before the first page commit.

        Raises:
            If SQLite cannot read the cursor."""
        # Entries-only databases have no progress table until the first page.
        if not self._lookup(
            "SELECT name FROM sqlite_master WHERE type='table' AND name=?1",
            "moeqio_cursors",
        ):
            return None
        return self._lookup(
            "SELECT token FROM moeqio_cursors WHERE namespace = ?1", namespace
        )

    def commit_page(
        self, namespace: String, expected: Optional[String], next_token: String,
        entries: List[Entry],
    ) raises -> BatchResult:
        """Commit immutable records and advance progress atomically.

        Args:
            namespace: Cursor identifier; record keys remain shared across namespaces.
            expected: Previously read token or None for the initial page.
            next_token: New opaque token distinct from the current one.
            entries: Records to insert or replay with identical values.

        Returns:
            Insert and exact replay counts with zero updates.

        Raises:
            On stale or unchanged progress, conflicting content or SQLite failure.
            Read the cursor again before retrying."""
        self._exec("BEGIN IMMEDIATE", "begin")
        try:
            self._exec(
                "CREATE TABLE IF NOT EXISTS moeqio_cursors ("
                "namespace TEXT PRIMARY KEY NOT NULL, token TEXT NOT NULL)",
                "initialize cursors",
            )
            var current = self.cursor(namespace)
            if Bool(current) != Bool(expected) or (
                current and current.value() != expected.value()
            ):
                raise Error("SQLite stale cursor")
            if current and current.value() == next_token:
                raise Error("SQLite cursor did not advance")
            var counts = BatchResult(0, 0, 0)
            for i in range(len(entries)):
                ref row = entries[i]
                if self._once(row.key, row.value):
                    counts.inserted += 1
                else:
                    counts.replayed += 1
            if not self._put(
                "INSERT INTO moeqio_cursors(namespace,token) VALUES(?1,?2) "
                "ON CONFLICT(namespace) DO UPDATE SET token=excluded.token",
                namespace, next_token,
            ):
                raise Error("SQLite cursor write failed")
            self._exec("COMMIT", "commit")
            return counts^
        except error:
            self._rollback()
            raise error^

    def insert_if_absent(self, key: String, value: String) raises -> Bool:
        """Insert without overwriting a stored value.

        Args:
            key: Record identifier.
            value: Content used only for a new key.

        Returns:
            True on insert, False for any existing key regardless of content.

        Raises:
            If SQLite cannot execute the insert."""
        return self._put(
            "INSERT INTO entries(key,value) VALUES(?1,?2) ON CONFLICT(key) DO NOTHING",
            key, value,
        )

    def insert_once(self, key: String, value: String) raises -> Bool:
        """Enforce immutable content in an immediate transaction.

        Args:
            key: Stable replay identifier.
            value: Content that must match on replay.

        Returns:
            True on insert or False on exact replay.

        Raises:
            If stored content differs or the SQLite transaction fails."""
        self._exec("BEGIN IMMEDIATE", "begin")
        try:
            var inserted = self._once(key, value)
            self._exec("COMMIT", "commit")
            return inserted
        except error:
            self._rollback()
            raise error^

    def _once(self, key: String, value: String) raises -> Bool:
        if self.insert_if_absent(key, value):
            return True
        var current = self.get(key)
        if not current or current.value() != value:
            raise Error("SQLite insert_once conflict")
        return False

    def _rollback(self) raises:
        if not external_call["sqlite3_get_autocommit", c_int](self._db):
            self._exec("ROLLBACK", "rollback")

    def update_existing(self, key: String, value: String) raises -> Bool:
        """Update in place; return False if no row matched the key.

        Args:
            key: Lookup key.
            value: Value (String).

        Returns:
            The Bool result of `update_existing`.

        Raises:
            Propagates errors from the underlying sqlite operations.
        """
        return self._put("UPDATE entries SET value = ?2 WHERE key = ?1", key, value)

    def _put(self, sql: StaticString, key: String, value: String) raises -> Bool:
        var stmt = self._prepare(sql)
        try:
            self._bind(stmt, 1, key)
            self._bind(stmt, 2, value)
            var rc = external_call["sqlite3_step", c_int](stmt)
            if rc != _DONE:
                _check(rc, "write")
            return external_call["sqlite3_changes", c_int](self._db) != 0
        finally:
            _ = external_call["sqlite3_finalize", c_int](stmt)

    def get(self, key: String) raises -> Optional[String]:
        """Get for SQLiteStore.

        Args:
            key: Lookup key.

        Returns:
            The Optional[String] result of `get`.

        Raises:
            Reported failures include: SQLite returned NULL for a required value.
        """
        return self._lookup("SELECT value FROM entries WHERE key = ?1", key)

    def _lookup(self, sql: StaticString, key: String) raises -> Optional[String]:
        var stmt = self._prepare(sql)
        try:
            self._bind(stmt, 1, key)
            var rc = external_call["sqlite3_step", c_int](stmt)
            if rc == _DONE:
                return None
            if rc != _ROW:
                _check(rc, "select")
            var bytes = external_call["sqlite3_column_text", _NullableHandle](
                stmt, c_int(0)
            )
            if not bytes:
                _check(
                    external_call["sqlite3_errcode", c_int](self._db),
                    "read text",
                )
                raise Error("SQLite returned NULL for a required value")
            var size = external_call["sqlite3_column_bytes", c_int](
                stmt, c_int(0)
            )
            var owned = String(
                from_utf8=Span(unsafe_ptr=bytes.take(), length=Int(size))
            )
            return Optional(owned^)
        finally:
            _ = external_call["sqlite3_finalize", c_int](stmt)