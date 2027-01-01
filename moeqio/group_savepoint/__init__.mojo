"""Grouped imports for the SQLiteStore entries schema."""
from std.ffi import c_int, external_call
from moeqio.storage.sqlite import Entry

comptime _DB = Pointer[UInt8, MutUntrackedOrigin]


def _check(rc: c_int, operation: StaticString) raises:
    if rc != 0:
        raise Error(String(operation, ": SQLite ", Int(rc)))


def _exec(db: _DB, sql: StaticString) raises:
    var null = Optional[_DB](None)
    _check(
        external_call["sqlite3_exec", c_int](
            db, sql.unsafe_ptr(), null, null, null
        ),
        sql,
    )


struct GroupImport(Movable):
    """One connection and outer transaction. Drop without commit rolls back."""

    var _db: Optional[_DB]
    var _section_open: Bool

    def __init__(out self, path: String) raises:
        """Initialize GroupImport using the supplied configuration.

        Args:
            path: Path to use.

        Raises:
            Reported failures include: SQLite path contains NUL; SQLite path is empty.
        """
        var filename = List[UInt8]()
        for byte in path.as_bytes():
            if byte == 0:
                raise Error("SQLite path contains NUL")
            filename.append(byte)
        if not filename:
            raise Error("SQLite path is empty")
        filename.append(0)
        var db = Optional[_DB](None)
        var rc = external_call["sqlite3_open_v2", c_int](
            filename.unsafe_ptr(), Pointer(to=db), c_int(2), Optional[_DB](None)
        )
        try:
            _check(rc, "open")
            _exec(db.value(), "BEGIN IMMEDIATE")
        except error:
            if db:
                _ = external_call["sqlite3_close_v2", c_int](db.take())
            raise error^
        self._db = db^
        self._section_open = False

    def _close(mut self):
        if self._db:
            _ = external_call["sqlite3_close_v2", c_int](self._db.take())

    def __deinit__(deinit self):
        """Deinit for GroupImport."""
        self._close()

    def _active(self) raises -> _DB:
        if not self._db:
            raise Error("group import is closed")
        return self._db.value()

    def insert_group(mut self, entries: List[Entry]) raises -> Bool:
        """False means a duplicate primary key rejected this entire group.

        Args:
            entries: Entries (List[Entry]).

        Returns:
            True if staged for commit, False on a duplicate primary key.
            Exact UTF-8 byte lengths preserve embedded NULs. Earlier groups
            remain pending after a collision; other SQL errors abort the import.

        Raises:
            Propagates errors from the underlying group savepoint operations.
        """
        var db = self._active()
        try:
            _exec(db, "SAVEPOINT import_group")
            var accepted = True
            for i in range(len(entries)):
                var key = entries[i].key.as_bytes()
                var value = entries[i].value.as_bytes()
                var sql: StaticString = "INSERT INTO entries(key,value) VALUES(?1,?2)"
                var rc = external_call["moeqio_step_text_pair", c_int](
                    db,
                    sql.unsafe_ptr(),
                    key.unsafe_ptr(),
                    UInt64(len(key)),
                    value.unsafe_ptr(),
                    UInt64(len(value)),
                )
                if rc == 1555:  # SQLITE_CONSTRAINT_PRIMARYKEY
                    _exec(db, "ROLLBACK TO import_group")
                    accepted = False
                    break
                _check(rc, "insert")
            _exec(db, "RELEASE import_group")
            return accepted
        except error:
            self._close()  # Never publish after an unexpected or cleanup error.
            raise error^

    def begin_section(mut self) raises:
        """Begin section for GroupImport.

        Raises:
            Reported failures include: section already open.
        """
        var db = self._active()
        if self._section_open:
            raise Error("section already open")
        try:
            _exec(db, "SAVEPOINT import_section")
            self._section_open = True
        except error:
            self._close()
            raise error^

    def _finish_section(mut self, discard: Bool) raises:
        var db = self._active()
        if not self._section_open:
            raise Error("no open section")
        try:
            if discard:
                _exec(db, "ROLLBACK TO import_section")
            _exec(db, "RELEASE import_section")
            self._section_open = False
        except error:
            self._close()
            raise error^

    def accept_section(mut self) raises:
        """Accept section for GroupImport.

        Raises:
            Propagates errors from the underlying group savepoint operations.
        """
        self._finish_section(False)

    def discard_section(mut self) raises:
        """Discard section for GroupImport.

        Raises:
            Propagates errors from the underlying group savepoint operations.
        """
        self._finish_section(True)

    def commit(mut self) raises:
        """Commit for GroupImport.

        Raises:
            Reported failures include: finish the section before committing.
        """
        var db = self._active()
        if self._section_open:
            raise Error("finish the section before committing")
        try:
            _exec(db, "COMMIT")
        finally:
            self._close()

    def rollback(mut self) raises:
        """Rollback for GroupImport.

        Raises:
            Propagates errors from the underlying group savepoint operations.
        """
        try:
            _exec(self._active(), "ROLLBACK")
        finally:
            self._close()
