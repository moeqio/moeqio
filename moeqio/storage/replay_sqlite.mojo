"""Internal SQLite batch replay: identical pairs are no-ops; conflicts roll back."""

from std.ffi import c_int, external_call
from moeqio.storage.sqlite import (
    Entry,
    SQLiteStore,
    _check,
    _BUSY,
    _DONE,
    _ROW,
    _NullableHandle,
)


def _require_match(store: SQLiteStore, entry: Entry) raises:
    var stmt = store._prepare(
        "SELECT 1 FROM replay_records WHERE id = ?1 AND content = ?2"
    )
    try:
        store._bind(stmt, 1, entry.key)
        store._bind(stmt, 2, entry.value)
        var rc = external_call["sqlite3_step", c_int](stmt)
        if rc == _DONE:
            raise Error("replay conflict: ID already has different content")
        if rc != _ROW:
            _check(rc, "compare replay")
    finally:
        _ = external_call["sqlite3_finalize", c_int](stmt)


def _boundary(
    store: SQLiteStore, sql: StaticString, operation: StaticString
) raises -> Bool:
    # Capture the result of the statement itself, before rollback/close.
    var null = _NullableHandle(None)
    var rc = external_call["sqlite3_exec", c_int](
        store._db, sql.unsafe_ptr(), null, null, null
    )
    if (rc & 255) == _BUSY:
        return False
    _check(rc, operation)
    return True


def _try_replay(path: String, entries: List[Entry]) raises -> Bool:
    """False only for BUSY acquiring the writer or committing its transaction.
    """
    var store = SQLiteStore(path, create=True)
    if not _boundary(store, "BEGIN IMMEDIATE", "begin replay"):
        return False
    try:
        store._exec(
            (
                "CREATE TABLE IF NOT EXISTS replay_records (id TEXT PRIMARY KEY"
                " NOT NULL, content TEXT NOT NULL)"
            ),
            "initialize replay",
        )
        var stmt = store._prepare(
            "INSERT INTO replay_records(id, content) VALUES (?1, ?2) ON"
            " CONFLICT(id) DO NOTHING"
        )
        try:
            for i in range(len(entries)):
                store._bind(stmt, 1, entries[i].key)
                store._bind(stmt, 2, entries[i].value)
                var rc = external_call["sqlite3_step", c_int](stmt)
                if rc != _DONE:
                    _check(rc, "insert replay")
                if not external_call["sqlite3_changes", c_int](store._db):
                    _require_match(store, entries[i])
                _check(
                    external_call["sqlite3_reset", c_int](stmt), "reset insert"
                )
        finally:
            _ = external_call["sqlite3_finalize", c_int](stmt)
        if _boundary(store, "COMMIT", "commit replay"):
            return True
    except error:
        if not external_call["sqlite3_get_autocommit", c_int](store._db):
            store._exec("ROLLBACK", "rollback replay")
        raise error^
    # COMMIT BUSY leaves the transaction active; never advertise a retry
    # until the entire failed attempt has been rolled back.
    store._exec("ROLLBACK", "rollback replay")
    return False


def _replay(path: String, entries: List[Entry]) raises:
    if not _try_replay(path, entries):
        _check(_BUSY, "replay")
